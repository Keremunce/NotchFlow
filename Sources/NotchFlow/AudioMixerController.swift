import AppKit
import AudioToolbox
import Combine
import CoreAudio
import Foundation
import NotchFlowCore
import os

struct MixedAppItem: Identifiable, Equatable {
    let id: String
    let name: String
    let bundleID: String
    let mainPID: Int32
    let icon: NSImage?
    let processObjectIDs: [AudioObjectID]
    let isPlayingAudio: Bool
    var volume: Float
    var isMuted: Bool

    static func == (lhs: MixedAppItem, rhs: MixedAppItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.bundleID == rhs.bundleID &&
        lhs.mainPID == rhs.mainPID &&
        lhs.processObjectIDs == rhs.processObjectIDs &&
        lhs.isPlayingAudio == rhs.isPlayingAudio &&
        lhs.volume == rhs.volume &&
        lhs.isMuted == rhs.isMuted
    }
}

/// Thread-safe lock-free gain holder read on CoreAudio's real-time IO thread.
private final class AtomicGainBox: @unchecked Sendable {
    private let lock: OSAllocatedUnfairLock<Float>

    init(initialGain: Float) {
        self.lock = OSAllocatedUnfairLock(initialState: initialGain)
    }

    func set(_ value: Float) {
        lock.withLock { $0 = value }
    }

    func get() -> Float {
        lock.withLock { $0 }
    }
}

/// Active CoreAudio process tap + private aggregate device pipeline for a single app.
@available(macOS 14.2, *)
private final class ActiveAppTap {
    let appID: String
    let tappedObjectIDs: [AudioObjectID]
    let outputDeviceUID: String
    let gainBox: AtomicGainBox

    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var aggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?

    init(appID: String, tappedObjectIDs: [AudioObjectID], outputDeviceUID: String, initialGain: Float) throws {
        self.appID = appID
        self.tappedObjectIDs = tappedObjectIDs
        self.outputDeviceUID = outputDeviceUID
        self.gainBox = AtomicGainBox(initialGain: initialGain)
        try start()
    }

    deinit {
        stop()
    }

    func setGain(_ gain: Float) {
        gainBox.set(gain)
    }

    private func start() throws {
        let description = CATapDescription(stereoMixdownOfProcesses: tappedObjectIDs)
        description.name = "NotchFlow-\(appID)"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped

        var newTapID: AudioObjectID = kAudioObjectUnknown
        let tapStatus = AudioHardwareCreateProcessTap(description, &newTapID)
        guard tapStatus == noErr, newTapID != kAudioObjectUnknown else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(tapStatus))
        }
        tapID = newTapID

        let aggDict: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "com.keremunce.notchflow.agg.\(UUID().uuidString)",
            kAudioAggregateDeviceNameKey: "NotchFlow-\(appID)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceClockDeviceKey: outputDeviceUID,
            kAudioAggregateDeviceSubDeviceListKey: [
                [
                    kAudioSubDeviceUIDKey: outputDeviceUID,
                    kAudioSubDeviceDriftCompensationKey: 0
                ]
            ],
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                    kAudioSubTapDriftCompensationKey: 1
                ]
            ]
        ]

        var newAggregateID: AudioObjectID = kAudioObjectUnknown
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDict as CFDictionary, &newAggregateID)
        guard aggStatus == noErr, newAggregateID != kAudioObjectUnknown else {
            AudioHardwareDestroyProcessTap(newTapID)
            tapID = kAudioObjectUnknown
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(aggStatus))
        }
        aggregateDeviceID = newAggregateID

        let gainHolder = gainBox
        var newIOProcID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&newIOProcID, newAggregateID, nil) {
            _, inInputData, _, outOutputData, _ in
            let gain = gainHolder.get()
            let inputBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            let outputBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)

            if gain <= 0.001 || inputBuffers.count == 0 {
                for outBuf in outputBuffers {
                    if let outPtr = outBuf.mData {
                        memset(outPtr, 0, Int(outBuf.mDataByteSize))
                    }
                }
                return
            }

            // Fast path: matching buffer layout (e.g. stereo interleaved -> stereo interleaved)
            if inputBuffers.count == 1 && outputBuffers.count == 1 &&
                inputBuffers[0].mNumberChannels == outputBuffers[0].mNumberChannels {
                let inBuf = inputBuffers[0]
                let outBuf = outputBuffers[0]
                guard let inData = inBuf.mData, let outData = outBuf.mData else { return }

                let copyBytes = min(Int(inBuf.mDataByteSize), Int(outBuf.mDataByteSize))
                let sampleCount = copyBytes / MemoryLayout<Float>.size
                let inFloats = inData.bindMemory(to: Float.self, capacity: sampleCount)
                let outFloats = outData.bindMemory(to: Float.self, capacity: sampleCount)
                for i in 0..<sampleCount {
                    outFloats[i] = inFloats[i] * gain
                }
                if Int(outBuf.mDataByteSize) > copyBytes {
                    memset(outData.advanced(by: copyBytes), 0, Int(outBuf.mDataByteSize) - copyBytes)
                }
                return
            }

            // Interleaved stereo tap -> non-interleaved mono output buffers
            if inputBuffers.count == 1 && inputBuffers[0].mNumberChannels == 2 && outputBuffers.count >= 2 {
                let inBuf = inputBuffers[0]
                guard let inData = inBuf.mData else { return }
                let inSampleCount = Int(inBuf.mDataByteSize) / MemoryLayout<Float>.size
                let inFrames = inSampleCount / 2
                let inFloats = inData.bindMemory(to: Float.self, capacity: inSampleCount)

                for ch in 0..<outputBuffers.count {
                    let outBuf = outputBuffers[ch]
                    guard let outData = outBuf.mData else { continue }
                    let outFrames = Int(outBuf.mDataByteSize) / MemoryLayout<Float>.size
                    let outFloats = outData.bindMemory(to: Float.self, capacity: outFrames)
                    if ch < 2 {
                        let framesToCopy = min(inFrames, outFrames)
                        for f in 0..<framesToCopy {
                            outFloats[f] = inFloats[f * 2 + ch] * gain
                        }
                        if outFrames > framesToCopy {
                            memset(outData.advanced(by: framesToCopy * MemoryLayout<Float>.size), 0, (outFrames - framesToCopy) * MemoryLayout<Float>.size)
                        }
                    } else {
                        memset(outData, 0, Int(outBuf.mDataByteSize))
                    }
                }
                return
            }

            // General buffer-by-buffer fallback
            for idx in 0..<outputBuffers.count {
                let outBuf = outputBuffers[idx]
                guard let outData = outBuf.mData else { continue }
                if idx < inputBuffers.count, let inData = inputBuffers[idx].mData {
                    let copyBytes = min(Int(inputBuffers[idx].mDataByteSize), Int(outBuf.mDataByteSize))
                    let sampleCount = copyBytes / MemoryLayout<Float>.size
                    let inFloats = inData.bindMemory(to: Float.self, capacity: sampleCount)
                    let outFloats = outData.bindMemory(to: Float.self, capacity: sampleCount)
                    for i in 0..<sampleCount {
                        outFloats[i] = inFloats[i] * gain
                    }
                    if Int(outBuf.mDataByteSize) > copyBytes {
                        memset(outData.advanced(by: copyBytes), 0, Int(outBuf.mDataByteSize) - copyBytes)
                    }
                } else {
                    memset(outData, 0, Int(outBuf.mDataByteSize))
                }
            }
        }

        guard ioStatus == noErr, let createdIOProc = newIOProcID else {
            AudioHardwareDestroyAggregateDevice(newAggregateID)
            AudioHardwareDestroyProcessTap(newTapID)
            aggregateDeviceID = kAudioObjectUnknown
            tapID = kAudioObjectUnknown
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(ioStatus))
        }
        ioProcID = createdIOProc

        let startStatus = AudioDeviceStart(newAggregateID, createdIOProc)
        guard startStatus == noErr else {
            AudioDeviceDestroyIOProcID(newAggregateID, createdIOProc)
            AudioHardwareDestroyAggregateDevice(newAggregateID)
            AudioHardwareDestroyProcessTap(newTapID)
            ioProcID = nil
            aggregateDeviceID = kAudioObjectUnknown
            tapID = kAudioObjectUnknown
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(startStatus))
        }
    }

    func stop() {
        if let ioProcID, aggregateDeviceID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateDeviceID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateDeviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = kAudioObjectUnknown
        }
    }
}

/// Manages system master output volume and per-application CoreAudio Process Taps.
@MainActor
final class AudioMixerController: ObservableObject {
    @Published private(set) var masterVolume: Float = 0.5
    @Published private(set) var isMasterMuted: Bool = false
    @Published private(set) var outputDeviceName: String = "Ses Çıkışı"
    @Published private(set) var apps: [MixedAppItem] = []
    @Published private(set) var statusError: String?

    private var defaultOutputDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var defaultOutputUID: String = ""

    private var appVolumes: [String: Float] = [:]
    private var appMutes: [String: Bool] = [:]
    private var activeTaps: [String: Any] = [:]

    private let listenerQueue = DispatchQueue(label: "com.keremunce.notchflow.coreaudio", qos: .userInitiated)
    private var systemListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var deviceListeners: [(AudioDeviceID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var refreshTimer: Timer?

    init() {
        refreshOutputDeviceAndMaster()
        refreshApps()
        installSystemListeners()
        installWorkspaceObservers()
    }

    deinit {
        refreshTimer?.invalidate()
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        for (addr, block) in systemListeners {
            var mutableAddr = addr
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &mutableAddr, listenerQueue, block)
        }
        for (devID, addr, block) in deviceListeners {
            var mutableAddr = addr
            AudioObjectRemovePropertyListenerBlock(devID, &mutableAddr, listenerQueue, block)
        }
    }

    func setLivePolling(enabled: Bool) {
        if enabled {
            refreshOutputDeviceAndMaster()
            refreshApps()
            guard refreshTimer == nil else { return }
            let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshApps()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            refreshTimer = timer
        } else {
            refreshTimer?.invalidate()
            refreshTimer = nil
        }
    }

    // MARK: - Master Volume Controls

    func setMasterVolume(_ value: Float) {
        let clamped = AudioMixerLogic.clampVolume(value)
        masterVolume = clamped
        guard defaultOutputDeviceID != kAudioObjectUnknown else { return }

        var scalar = Float32(clamped)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectSetPropertyData(
            defaultOutputDeviceID,
            &addr,
            0,
            nil,
            UInt32(MemoryLayout<Float32>.size),
            &scalar
        )
        if status != noErr {
            // Fallback to left/right channel scalars for external DACs/monitors
            for ch: UInt32 in [1, 2] {
                var chAddr = AudioObjectPropertyAddress(
                    mSelector: kAudioDevicePropertyVolumeScalar,
                    mScope: kAudioDevicePropertyScopeOutput,
                    mElement: ch
                )
                AudioObjectSetPropertyData(defaultOutputDeviceID, &chAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &scalar)
            }
        }
        if clamped > 0.01 && isMasterMuted {
            setMasterMuted(false)
        }
    }

    func toggleMasterMute() {
        setMasterMuted(!isMasterMuted)
    }

    private func setMasterMuted(_ muted: Bool) {
        isMasterMuted = muted
        guard defaultOutputDeviceID != kAudioObjectUnknown else { return }
        var val: UInt32 = muted ? 1 : 0
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(defaultOutputDeviceID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &val)
    }

    // MARK: - Per-App Volume & Mute Controls

    func setAppVolume(appID: String, volume: Float) {
        let clamped = AudioMixerLogic.clampVolume(volume)
        appVolumes[appID] = clamped
        if clamped > 0.01 && (appMutes[appID] == true) {
            appMutes[appID] = false
        }
        applyTapState(for: appID)
        updatePublishedAppState(for: appID)
    }

    func toggleAppMute(appID: String) {
        let nextMuted = !(appMutes[appID] ?? false)
        appMutes[appID] = nextMuted
        applyTapState(for: appID)
        updatePublishedAppState(for: appID)
    }

    func stopAllTaps() {
        if #available(macOS 14.2, *) {
            for (_, rawTap) in activeTaps {
                (rawTap as? ActiveAppTap)?.stop()
            }
        }
        activeTaps.removeAll()
    }

    // MARK: - App & CoreAudio Discovery

    func refreshApps() {
        let runningApps = NSWorkspace.shared.runningApplications
        var iconByPID: [Int32: NSImage] = [:]
        var iconByBundle: [String: NSImage] = [:]

        let appSnapshots: [RunningAppSnapshot] = runningApps.map { app in
            if let icon = app.icon {
                iconByPID[app.processIdentifier] = icon
                if let bid = app.bundleIdentifier?.lowercased() {
                    iconByBundle[bid] = icon
                }
            }
            return RunningAppSnapshot(
                pid: app.processIdentifier,
                bundleID: app.bundleIdentifier ?? "",
                name: app.localizedName ?? "",
                isRegular: app.activationPolicy == .regular
            )
        }

        let coreProcesses = fetchCoreAudioProcesses()
        let modifiedIDs = Set(
            appVolumes.keys.filter {
                AudioMixerLogic.shouldTap(volume: appVolumes[$0] ?? 1.0, isMuted: appMutes[$0] ?? false)
            } + appMutes.keys.filter { appMutes[$0] == true }
        )

        let entries = AudioMixerLogic.buildAppEntries(
            apps: appSnapshots,
            processes: coreProcesses,
            modifiedAppIDs: modifiedIDs
        )

        // Clean up taps for apps that closed
        let liveIDs = Set(entries.map(\.id))
        for trackedID in Array(activeTaps.keys) where !liveIDs.contains(trackedID) {
            removeTap(for: trackedID)
            appVolumes.removeValue(forKey: trackedID)
            appMutes.removeValue(forKey: trackedID)
        }

        apps = entries.map { entry in
            let icon = iconByPID[entry.mainPID] ?? iconByBundle[entry.bundleID.lowercased()]
            return MixedAppItem(
                id: entry.id,
                name: entry.name,
                bundleID: entry.bundleID,
                mainPID: entry.mainPID,
                icon: icon,
                processObjectIDs: entry.processObjectIDs,
                isPlayingAudio: entry.isPlayingAudio,
                volume: appVolumes[entry.id] ?? 1.0,
                isMuted: appMutes[entry.id] ?? false
            )
        }

        // Start or refresh taps for any muted/attenuated apps whose CoreAudio processes exist
        for entry in entries where (activeTaps[entry.id] != nil || modifiedIDs.contains(entry.id)) && !entry.processObjectIDs.isEmpty {
            syncActiveTapProcessesIfNeeded(entry: entry)
        }
    }

    private func updatePublishedAppState(for appID: String) {
        guard let idx = apps.firstIndex(where: { $0.id == appID }) else { return }
        apps[idx].volume = appVolumes[appID] ?? 1.0
        apps[idx].isMuted = appMutes[appID] ?? false
    }

    private func applyTapState(for appID: String) {
        guard #available(macOS 14.2, *) else {
            statusError = "Uygulama bazlı ses için macOS 14.2+ gerekir."
            return
        }
        guard let item = apps.first(where: { $0.id == appID }) else { return }

        let vol = appVolumes[appID] ?? 1.0
        let muted = appMutes[appID] ?? false
        let needsTap = AudioMixerLogic.shouldTap(volume: vol, isMuted: muted)

        if !needsTap {
            removeTap(for: appID)
            statusError = nil
            return
        }

        let gain = AudioMixerLogic.effectiveGain(volume: vol, isMuted: muted)

        if let existing = activeTaps[appID] as? ActiveAppTap {
            if existing.tappedObjectIDs == item.processObjectIDs && existing.outputDeviceUID == defaultOutputUID {
                existing.setGain(gain)
                return
            }
            existing.stop()
            activeTaps.removeValue(forKey: appID)
        }

        guard !item.processObjectIDs.isEmpty else {
            statusError = "\(item.name) için henüz aktif ses akışı yok (ses çıkışı başlayınca otomatik bağlanır)."
            return
        }
        guard !defaultOutputUID.isEmpty else {
            statusError = "Varsayılan ses çıkış aygıtı bulunamadı."
            return
        }

        do {
            let tap = try ActiveAppTap(
                appID: appID,
                tappedObjectIDs: item.processObjectIDs,
                outputDeviceUID: defaultOutputUID,
                initialGain: gain
            )
            activeTaps[appID] = tap
            statusError = nil
        } catch {
            statusError = "CoreAudio izni veya ses tap hatası (\(error.localizedDescription)). Sistem Ayarları > Ses Kaydı iznini kontrol et."
        }
    }

    private func syncActiveTapProcessesIfNeeded(entry: AppAudioEntry) {
        guard #available(macOS 14.2, *) else { return }
        if let existing = activeTaps[entry.id] as? ActiveAppTap {
            if existing.tappedObjectIDs != entry.processObjectIDs || existing.outputDeviceUID != defaultOutputUID {
                applyTapState(for: entry.id)
            }
        } else {
            applyTapState(for: entry.id)
        }
    }

    private func removeTap(for appID: String) {
        if #available(macOS 14.2, *) {
            (activeTaps[appID] as? ActiveAppTap)?.stop()
        }
        activeTaps.removeValue(forKey: appID)
    }

    private func rebuildAllActiveTapsForOutputChange() {
        let activeIDs = Array(activeTaps.keys)
        for appID in activeIDs {
            removeTap(for: appID)
            applyTapState(for: appID)
        }
    }

    // MARK: - CoreAudio Queries & Listeners

    private func refreshOutputDeviceAndMaster() {
        var devID: AudioDeviceID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &devID)
        guard status == noErr, devID != kAudioObjectUnknown else { return }

        let deviceChanged = (devID != defaultOutputDeviceID)
        defaultOutputDeviceID = devID

        if deviceChanged {
            installDeviceListeners(for: devID)
        }

        // Device UID
        var uidRef: Unmanaged<CFString>?
        var uSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var uAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(devID, &uAddr, 0, nil, &uSize, &uidRef) == noErr {
            defaultOutputUID = (uidRef?.takeRetainedValue() as String?) ?? ""
        }

        // Device Name
        var nameRef: Unmanaged<CFString>?
        var nSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var nAddr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(devID, &nAddr, 0, nil, &nSize, &nameRef) == noErr {
            outputDeviceName = (nameRef?.takeRetainedValue() as String?) ?? "Ses Çıkışı"
        }

        refreshMasterValuesOnly()

        if deviceChanged && !activeTaps.isEmpty {
            rebuildAllActiveTapsForOutputChange()
        }
    }

    private func refreshMasterValuesOnly() {
        guard defaultOutputDeviceID != kAudioObjectUnknown else { return }

        var vol: Float32 = masterVolume
        var vSize = UInt32(MemoryLayout<Float32>.size)
        var vAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(defaultOutputDeviceID, &vAddr, 0, nil, &vSize, &vol) == noErr {
            masterVolume = AudioMixerLogic.clampVolume(vol)
        }

        var mute: UInt32 = 0
        var mSize = UInt32(MemoryLayout<UInt32>.size)
        var mAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(defaultOutputDeviceID, &mAddr, 0, nil, &mSize, &mute) == noErr {
            isMasterMuted = (mute != 0)
        }
    }

    private func fetchCoreAudioProcesses() -> [CoreAudioProcessSnapshot] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size > 0 else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objs = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &objs) == noErr else {
            return []
        }

        return objs.map { obj in
            var pid: pid_t = 0
            var pSize = UInt32(MemoryLayout<pid_t>.size)
            var pAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectGetPropertyData(obj, &pAddr, 0, nil, &pSize, &pid)

            var bidRef: Unmanaged<CFString>?
            var bSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var bAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectGetPropertyData(obj, &bAddr, 0, nil, &bSize, &bidRef)
            let bid = (bidRef?.takeRetainedValue() as String?) ?? ""

            var runningOut: UInt32 = 0
            var rSize = UInt32(MemoryLayout<UInt32>.size)
            var rAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectGetPropertyData(obj, &rAddr, 0, nil, &rSize, &runningOut)

            return CoreAudioProcessSnapshot(
                objectID: obj,
                pid: pid,
                bundleID: bid,
                isRunningOutput: runningOut != 0
            )
        }
    }

    private func installSystemListeners() {
        var devAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshOutputDeviceAndMaster()
            }
        }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devAddr, listenerQueue, devBlock)
        systemListeners.append((devAddr, devBlock))

        var procAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let procBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshApps()
            }
        }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &procAddr, listenerQueue, procBlock)
        systemListeners.append((procAddr, procBlock))
    }

    private func installDeviceListeners(for deviceID: AudioDeviceID) {
        for (oldID, addr, block) in deviceListeners {
            var mutableAddr = addr
            AudioObjectRemovePropertyListenerBlock(oldID, &mutableAddr, listenerQueue, block)
        }
        deviceListeners.removeAll()

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let volBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.refreshMasterValuesOnly()
            }
        }
        AudioObjectAddPropertyListenerBlock(deviceID, &volAddr, listenerQueue, volBlock)
        deviceListeners.append((deviceID, volAddr, volBlock))

        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, listenerQueue, volBlock)
        deviceListeners.append((deviceID, muteAddr, volBlock))
    }

    private func installWorkspaceObservers() {
        let nc = NSWorkspace.shared.notificationCenter
        let launchObs = nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refreshApps()
            }
        }
        let termObs = nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refreshApps()
            }
        }
        workspaceObservers = [launchObs, termObs]
    }
}
