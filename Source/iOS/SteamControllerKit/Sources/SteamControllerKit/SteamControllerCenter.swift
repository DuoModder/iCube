import Foundation
#if canImport(CoreBluetooth)
import CoreBluetooth
#endif
#if os(iOS)
import GameController
#endif

/// Receives connection and input events. Every method is called on the main queue.
public protocol SteamControllerDelegate: AnyObject {
    func steamControllerCenter(_ center: SteamControllerCenter, didUpdate controller: SteamController)
    func steamControllerCenter(_ center: SteamControllerCenter, controllersDidChange controllers: [SteamController])
}

public extension SteamControllerDelegate {
    func steamControllerCenter(_ center: SteamControllerCenter, didUpdate controller: SteamController) {}
    func steamControllerCenter(_ center: SteamControllerCenter, controllersDidChange controllers: [SteamController]) {}
}

/// Finds 2026 Steam Controllers over Bluetooth and turns their reports into
/// gamepad samples.
///
/// Create one, set `onGamepadState` or `delegate`, then call `start()`. The
/// driver is on by default (`SteamControllerPreferences`). While it is on it
/// turns off the pad's keyboard and mouse mode and keeps that mode off.
///
/// Set `publishExtendedGamepad` to also expose the first pad as a hidden
/// `GCController` extended gamepad (iOS). Leave it false when the app only
/// wants the samples.
///
/// Callbacks run on the main queue. Read `controllers` from the main queue.
#if canImport(CoreBluetooth)
public final class SteamControllerCenter: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    public weak var delegate: SteamControllerDelegate?
    public var onGamepadState: ((SteamController) -> Void)?
    public var onControllersChange: (([SteamController]) -> Void)?
    /// True while keyboard events from the pad's lizard-mode keyboard should be ignored.
    public var onSystemKeyboardSuppressionChange: ((Bool) -> Void)?
    /// Fires when the hidden extended gamepad is published or removed (iOS).
    public var onExtendedControllerChange: (() -> Void)?

    /// When true, the first connected pad is also a `GCController` (iOS only).
    public var publishExtendedGamepad = false
    /// Applied to the next report. Safe to change from the main queue while running.
    public var inputOptions: SteamInputOptions {
        get { lock.lock(); defer { lock.unlock() }; return optionsStorage }
        set { lock.lock(); optionsStorage = newValue; lock.unlock() }
    }
    public private(set) var controllers: [SteamController] = []
    private var optionsStorage = SteamInputOptions.standard

    #if os(iOS)
    public var extendedController: GCController? { pads.controller }
    private let pads = SteamVirtualGamepad()
    #endif

    private let radio = DispatchQueue(label: "steamcontrollerkit.bluetooth", qos: .userInteractive)
    private let lock = NSLock()
    private var central: CBCentralManager?
    private var slots: [UUID: Slot] = [:]
    private var order: [UUID] = []
    private var radioOn = false
    private var scanning = false
    private var poll: DispatchSourceTimer?
    private var lizardRefresh: DispatchSourceTimer?
    private var preferenceObserver: NSObjectProtocol?
    private var lizardSession = false
    private let fanout = SteamBridgeFanout()

    /// Sends each sample to `bridge` (button, stick, and trigger setters).
    public func addBridge(_ bridge: SteamGamepadBridge) {
        fanout.add(bridge)
    }

    private let valveService = CBUUID(string: SteamControllerGATT.service)
    private let settingsID = CBUUID(string: SteamControllerGATT.settings)
    private let stateID = CBUUID(string: SteamControllerGATT.stateReport)
    private let batteryID = CBUUID(string: SteamControllerGATT.batteryReport)
    private let inputID = CBUUID(string: SteamControllerGATT.inputReport)
    private let timestampedID = CBUUID(string: SteamControllerGATT.timestampedInputReport)
    private let deviceInfo = CBUUID(string: "180A")

    public override init() {
        super.init()
        #if os(iOS)
        pads.onChange = { [weak self] in self?.onExtendedControllerChange?() }
        #endif
        SteamLizardGuard.onChange = { [weak self] drop in
            self?.onSystemKeyboardSuppressionChange?(drop)
        }
    }

    /// Starts listening. Does nothing until `SteamControllerPreferences.isEnabled`
    /// is true, and follows that switch until `stop()`.
    public func start() {
        if preferenceObserver == nil {
            preferenceObserver = NotificationCenter.default.addObserver(
                forName: SteamControllerPreferences.changedNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.applyPreference()
            }
        }
        applyPreference()
    }

    /// Stops Bluetooth, releases the extended gamepad, and forgets every pad.
    public func stop() {
        if let preferenceObserver {
            NotificationCenter.default.removeObserver(preferenceObserver)
            self.preferenceObserver = nil
        }
        radio.async { [weak self] in self?.stopRadio() }
    }

    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            pollConnected()
            startScanWindow()
            ensurePoll()
        } else {
            stopScanWindow()
            failAll()
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        connectIfNeeded(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([valveService])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        forget(peripheral.identifier, ready: false)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        forget(peripheral.identifier, ready: true)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services where service.uuid == valveService {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard service.uuid == valveService, let characteristics = service.characteristics else { return }
        lock.lock()
        let slot = slots[peripheral.identifier]
        lock.unlock()
        guard let slot else { return }

        var sawInput = false
        for characteristic in characteristics {
            switch characteristic.uuid {
            case settingsID:
                slot.settings = characteristic
            case inputID, timestampedID, stateID:
                sawInput = true
                peripheral.setNotifyValue(true, for: characteristic)
            case batteryID:
                peripheral.setNotifyValue(true, for: characteristic)
                peripheral.readValue(for: characteristic)
            default:
                break
            }
        }
        guard sawInput else { return }
        writeLizardOff(to: slot)
        slot.ready = true
        slot.name = peripheral.name ?? slot.name
        ensureLizardRefresh()
        publishList()
        DispatchQueue.main.async {
            if !self.lizardSession {
                self.lizardSession = true
                SteamLizardGuard.beginSession()
            }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let value = characteristic.value, !value.isEmpty else { return }
        lock.lock()
        let options = optionsStorage
        let slot = slots[peripheral.identifier]
        lock.unlock()
        guard let slot, slot.ready else { return }

        switch characteristic.uuid {
        case inputID:
            guard let state = SteamControllerGATT.parseState(value, reportID: SteamControllerGATT.inputReportID, options: options) else { return }
            slot.state = state
            deliver(slot)
        case timestampedID:
            guard let state = SteamControllerGATT.parseState(value, reportID: SteamControllerGATT.timestampedInputReportID, options: options) else { return }
            slot.state = state
            deliver(slot)
        case stateID:
            guard let state = SteamControllerGATT.parseState(value, reportID: SteamControllerGATT.stateReportID, options: options) else { return }
            slot.state = state
            deliver(slot)
        case batteryID:
            guard let battery = SteamControllerGATT.parseBattery(value), battery != slot.battery else { return }
            slot.battery = battery
            publishList()
        default:
            break
        }
    }

    private final class Slot {
        let peripheral: CBPeripheral
        var name: String
        var state = SteamGamepadState.idle
        var battery: SteamBattery?
        var settings: CBCharacteristic?
        var ready = false
        init(peripheral: CBPeripheral) {
            self.peripheral = peripheral
            self.name = peripheral.name ?? "Steam Controller"
        }
    }

    private func applyPreference() {
        if SteamControllerPreferences.isEnabled {
            radio.async { [weak self] in self?.startRadio() }
        } else {
            radio.async { [weak self] in self?.stopRadio() }
        }
    }

    private func startRadio() {
        guard !radioOn else { return }
        radioOn = true
        central = CBCentralManager(delegate: self, queue: radio, options: [
            CBCentralManagerOptionShowPowerAlertKey: false,
        ])
    }

    private func stopRadio() {
        radioOn = false
        poll?.cancel()
        poll = nil
        lizardRefresh?.cancel()
        lizardRefresh = nil
        stopScanWindow()
        let peripherals = slots.values.map { $0.peripheral }
        slots.removeAll()
        order.removeAll()
        for peripheral in peripherals {
            central?.cancelPeripheralConnection(peripheral)
        }
        central?.delegate = nil
        central = nil
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.controllers = []
            self.lizardSession = false
            SteamLizardGuard.endSession()
            #if os(iOS)
            self.pads.shutdown()
            #endif
            self.onControllersChange?([])
            self.delegate?.steamControllerCenter(self, controllersDidChange: [])
        }
    }

    private func ensurePoll() {
        guard poll == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: radio)
        timer.schedule(deadline: .now() + .seconds(5), repeating: .seconds(5), leeway: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self, self.radioOn else { return }
            self.pollConnected()
            let waiting = self.slots.values.contains { $0.ready } == false
            if waiting { self.startScanWindow() }
        }
        poll = timer
        timer.resume()
    }

    private func pollConnected() {
        guard let central, central.state == .poweredOn else { return }
        let direct = central.retrieveConnectedPeripherals(withServices: [valveService])
        let named = central.retrieveConnectedPeripherals(withServices: [deviceInfo])
            .filter { SteamControllerGATT.isValveName($0.name) }
        for peripheral in direct + named {
            connectIfNeeded(peripheral)
        }
    }

    private func startScanWindow() {
        guard let central, central.state == .poweredOn, !scanning, radioOn else { return }
        scanning = true
        central.scanForPeripherals(withServices: [valveService], options: nil)
        radio.asyncAfter(deadline: .now() + .seconds(30)) { [weak self] in
            self?.stopScanWindow()
        }
    }

    private func stopScanWindow() {
        if scanning, let central, central.state == .poweredOn {
            central.stopScan()
        }
        scanning = false
    }

    private func connectIfNeeded(_ peripheral: CBPeripheral) {
        lock.lock()
        if slots[peripheral.identifier] != nil || order.count >= 4 {
            lock.unlock()
            return
        }
        let slot = Slot(peripheral: peripheral)
        slots[peripheral.identifier] = slot
        order.append(peripheral.identifier)
        lock.unlock()
        peripheral.delegate = self
        central?.connect(peripheral, options: nil)
    }

    private func forget(_ id: UUID, ready: Bool) {
        lock.lock()
        let slot = slots.removeValue(forKey: id)
        order.removeAll { $0 == id }
        lock.unlock()
        guard slot != nil else { return }
        if ready { publishList() }
        if !slots.values.contains(where: { $0.ready }) {
            lizardRefresh?.cancel()
            lizardRefresh = nil
        }
    }

    private func failAll() {
        let ids = Array(slots.keys)
        for id in ids { forget(id, ready: false) }
        publishList()
    }

    private func writeLizardOff(to slot: Slot) {
        guard let settings = slot.settings else { return }
        let kind: CBCharacteristicWriteType = settings.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        slot.peripheral.writeValue(SteamControllerGATT.lizardModeOffCommand(), for: settings, type: kind)
    }

    private func ensureLizardRefresh() {
        guard lizardRefresh == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: radio)
        timer.schedule(deadline: .now() + .seconds(3), repeating: .seconds(3), leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for slot in self.slots.values where slot.ready {
                self.writeLizardOff(to: slot)
            }
        }
        lizardRefresh = timer
        timer.resume()
    }

    private func sdlSlot(for id: UUID) -> Int {
        var index = 0
        for existing in order {
            if existing == id { return index }
            if slots[existing]?.ready == true { index += 1 }
        }
        return index
    }

    private func snapshot() -> [SteamController] {
        lock.lock()
        var index = 0
        var ready: [SteamController] = []
        for id in order {
            guard let slot = slots[id], slot.ready else { continue }
            ready.append(SteamController(id: id, name: slot.name, state: slot.state, battery: slot.battery, sdlSlot: index))
            index += 1
        }
        lock.unlock()
        return ready
    }

    private func deliver(_ slot: Slot) {
        let id = slot.peripheral.identifier
        let controller = SteamController(id: id, name: slot.name, state: slot.state, battery: slot.battery, sdlSlot: sdlSlot(for: id))
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let index = self.controllers.firstIndex(where: { $0.id == id }) {
                self.controllers[index] = controller
            }
            #if os(iOS)
            if self.publishExtendedGamepad, self.controllers.first?.id == id || self.controllers.isEmpty {
                self.pads.apply(controller.state)
            }
            #endif
            self.fanout.push(controller)
            self.onGamepadState?(controller)
            self.delegate?.steamControllerCenter(self, didUpdate: controller)
        }
    }

    private func publishList() {
        let list = snapshot()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let gone = self.controllers.filter { old in !list.contains { $0.id == old.id } }
            for controller in gone { self.fanout.release(controller) }
            self.controllers = list
            if list.isEmpty {
                if self.lizardSession {
                    self.lizardSession = false
                    SteamLizardGuard.endSession()
                }
                #if os(iOS)
                self.pads.shutdown()
                #endif
            } else if !self.lizardSession {
                self.lizardSession = true
                SteamLizardGuard.beginSession()
            }
            #if os(iOS)
            if self.publishExtendedGamepad, let primary = list.first {
                self.pads.apply(primary.state)
            }
            #endif
            self.onControllersChange?(list)
            self.delegate?.steamControllerCenter(self, controllersDidChange: list)
        }
    }
}
#else
public final class SteamControllerCenter {
    public weak var delegate: SteamControllerDelegate?
    public var onGamepadState: ((SteamController) -> Void)?
    public var onControllersChange: (([SteamController]) -> Void)?
    public var onSystemKeyboardSuppressionChange: ((Bool) -> Void)?
    public var onExtendedControllerChange: (() -> Void)?
    public var publishExtendedGamepad = false
    public var inputOptions = SteamInputOptions.standard
    public private(set) var controllers: [SteamController] = []
    private let fanout = SteamBridgeFanout()

    public init() {}
    public func addBridge(_ bridge: SteamGamepadBridge) { fanout.add(bridge) }
    public func start() {}
    public func stop() {}
}
#endif
