import CoreAudio
import Foundation
import VolumeMonitorCore

public final class OutputDeviceMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private let listenerQueue = DispatchQueue(label: "com.volumemonitor.output-device")
    private var currentDeviceID = AudioObjectID(kAudioObjectUnknown)
    private var currentSnapshot = OutputDeviceSnapshot.unavailable
    private var isStarted = false

    private lazy var defaultDeviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.refreshDefaultDeviceAndListeners()
    }

    private lazy var devicePropertyListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.refreshSnapshot()
    }

    public init() {}

    public func start() {
        lock.lock()
        guard !isStarted else {
            lock.unlock()
            return
        }
        isStarted = true
        lock.unlock()

        var address = CoreAudioPropertyReader.defaultOutputAddress
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            listenerQueue,
            defaultDeviceListener
        )
        listenerQueue.async { [weak self] in self?.refreshDefaultDeviceAndListeners() }
    }

    public func stop() {
        lock.lock()
        let wasStarted = isStarted
        isStarted = false
        lock.unlock()
        guard wasStarted else { return }

        var address = CoreAudioPropertyReader.defaultOutputAddress
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            listenerQueue,
            defaultDeviceListener
        )

        listenerQueue.sync { [weak self] in
            guard let self else { return }
            removeDeviceListeners(from: currentDeviceID)
            currentDeviceID = AudioObjectID(kAudioObjectUnknown)
            setSnapshot(.unavailable)
        }
    }

    public func snapshot() -> OutputDeviceSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return currentSnapshot
    }

    public func refresh() {
        listenerQueue.async { [weak self] in self?.refreshSnapshot() }
    }

    /// 兜底：重读默认设备与音量。只靠属性通知时，漏掉一次（睡眠唤醒、插拔瞬间）
    /// 就会一直按旧音量估算，常驻数周的进程尤其如此。
    public func resync() {
        listenerQueue.async { [weak self] in
            guard let self else { return }
            lock.lock()
            let started = isStarted
            let before = currentSnapshot
            lock.unlock()
            guard started else { return }
            refreshDefaultDeviceAndListeners()
            let after = snapshot()
            if after != before {
                AppDiagnostics.log(
                    "device: resync caught change uid=\(after.uid ?? "-") vol=\(before.volumeScalar.map { "\($0)" } ?? "-")→\(after.volumeScalar.map { "\($0)" } ?? "-")"
                )
            }
        }
    }

    public func setVolumeScalar(_ value: Float) -> Bool {
        listenerQueue.sync {
            let changed = CoreAudioPropertyReader.setOutputVolume(
                value,
                deviceID: currentDeviceID,
                checkSettable: true
            )
            if changed { refreshSnapshot() }
            return changed
        }
    }

    private func refreshDefaultDeviceAndListeners() {
        let newDeviceID = CoreAudioPropertyReader.readDefaultOutputDeviceID()
        if newDeviceID != currentDeviceID {
            removeDeviceListeners(from: currentDeviceID)
            currentDeviceID = newDeviceID
            installDeviceListeners(on: newDeviceID)
        }
        refreshSnapshot()
    }

    private func refreshSnapshot() {
        guard currentDeviceID != kAudioObjectUnknown else {
            setSnapshot(.unavailable)
            return
        }

        let snapshot = OutputDeviceSnapshot(
            id: currentDeviceID,
            uid: CoreAudioPropertyReader.readString(
                objectID: currentDeviceID,
                selector: kAudioDevicePropertyDeviceUID
            ),
            name: CoreAudioPropertyReader.readString(
                objectID: currentDeviceID,
                selector: kAudioObjectPropertyName
            ),
            volumeScalar: CoreAudioPropertyReader.readOutputVolume(deviceID: currentDeviceID),
            isMuted: CoreAudioPropertyReader.readMute(deviceID: currentDeviceID)
        )
        setSnapshot(snapshot)
    }

    private func setSnapshot(_ snapshot: OutputDeviceSnapshot) {
        lock.lock()
        currentSnapshot = snapshot
        lock.unlock()
    }

    private func installDeviceListeners(on deviceID: AudioObjectID) {
        guard deviceID != kAudioObjectUnknown else { return }
        for var address in Self.observedDeviceAddresses {
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            AudioObjectAddPropertyListenerBlock(
                deviceID,
                &address,
                listenerQueue,
                devicePropertyListener
            )
        }
    }

    private func removeDeviceListeners(from deviceID: AudioObjectID) {
        guard deviceID != kAudioObjectUnknown else { return }
        for var address in Self.observedDeviceAddresses {
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            AudioObjectRemovePropertyListenerBlock(
                deviceID,
                &address,
                listenerQueue,
                devicePropertyListener
            )
        }
    }

    private static let observedDeviceAddresses: [AudioObjectPropertyAddress] = [
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 1
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 2
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    ]
}
