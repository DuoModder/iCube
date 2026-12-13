// Copyright 2026 DolphiniOS Project
// SPDX-License-Identifier: GPL-2.0-or-later

#if os(iOS)
import Foundation
import GameController
import SteamControllerKit

private let fileLog = ICubeLog.logger("SteamController")

/// Owns the Steam Controller driver for the life of the process.
///
/// The pad drops back into keyboard-and-mouse mode a few seconds after the
/// driver stops writing to it, including while a game covers the screen. This
/// object is started from `AppDelegate` and is not tied to a view controller.
///
/// `SteamControllerCenter.publishExtendedGamepad` stays off. That publisher
/// folds the D-pad into the left stick, which walks a GameCube character
/// whenever the D-pad is used while standing still. This session publishes its
/// own hidden virtual gamepad for the buttons Apple allows, and sends Start,
/// the D-pad, and the Wii + / - through the touchscreen devices in
/// `SteamPadMapping`.
final class SteamControllerSession {
  static let shared = SteamControllerSession()

  private let center = SteamControllerCenter()
  private let pad = SteamVirtualPad()
  private var observers: [NSObjectProtocol] = []
  private var bindingTimer: Timer?
  private var started = false
  private var applyingBindings = false
  private var lastGuide = false
  private var auxState: [AuxKey: Bool] = [:]

  private init() {}

  func start() {
    guard !started else { return }
    started = true
    pad.onControllerChange = { [weak self] in self?.applyBindings() }
    center.publishExtendedGamepad = false
    center.onGamepadState = { [weak self] controller in
      guard controller.sdlSlot == 0 else { return }
      self?.ingest(controller.state)
    }
    center.onControllersChange = { [weak self] list in
      guard let self else { return }
      if !list.contains(where: { $0.sdlSlot == 0 }) {
        let wasConnected = self.pad.controller != nil
        self.pad.shutdown()
        self.pushAux(SteamPadMapping.auxWrites(from: .idle))
        self.lastGuide = false
        if wasConnected {
          fileLog.info("[INPUT] Steam Controller disconnected")
        }
      }
    }
    observers.append(NotificationCenter.default.addObserver(
      forName: ControllerManager.assignmentsChanged, object: nil, queue: .main
    ) { [weak self] _ in
      self?.applyBindings()
    })
    bindingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      self?.applyBindings()
    }
    center.start()
    fileLog.info("[INPUT] Steam Controller driver started")
  }

  private func ingest(_ state: SteamGamepadState) {
    let menus = !TVEmulationBridge.isRunning() || EmuEventVC.isPauseOverlayVisible()
    pad.apply(face: SteamPadMapping.face(from: state),
              axes: SteamPadMapping.axes(from: state, stickFollowsDPad: menus))
    pushAux(SteamPadMapping.auxWrites(from: state))
    let guide = state.isPressed(.guide)
    if guide, !lastGuide {
      MainActor.assumeIsolated {
        PauseGestureTracker.shared.requestPauseMenu(reason: "steam-guide")
      }
    }
    lastGuide = guide
  }

  private func pushAux(_ writes: [SteamPadMapping.AuxWrite]) {
    var next: [AuxKey: Bool] = [:]
    for write in writes {
      next[AuxKey(controllerID: write.controllerID, button: write.button)] = write.pressed
    }
    for key in Set(auxState.keys).union(next.keys) {
      let pressed = next[key] ?? false
      if auxState[key] != pressed {
        TCManagerInterface.setButtonStateFor(key.button, controller: key.controllerID, state: pressed)
      }
    }
    auxState = next
  }

  /// Point Start, the D-pad, and Wii + / - at the spare touchscreen devices
  /// once Dolphin has this virtual pad assigned. Profile loads put the stock
  /// `Menu` and `D-Pad Up` rows back, and those inputs do not exist here, so
  /// this runs again after every assignment and about once a second.
  private func applyBindings() {
    guard !applyingBindings, let controller = pad.controller else { return }
    let qualifier = TVControllerMappingBridge.qualifiedName(for: controller) as String
    guard !qualifier.isEmpty else { return }
    applyingBindings = true
    defer { applyingBindings = false }
    let gc = (1 ... 4).map { TVControllerMappingBridge.defaultDevice(forGCPort: $0) as String }
    let wii = (1 ... 4).map { TVControllerMappingBridge.defaultDevice(forWiimote: $0) as String }
    for port in SteamPadMapping.matchingPorts(qualifier: qualifier, devices: gc) {
      write(SteamPadMapping.gcControls, port: port, gamecube: true)
    }
    for port in SteamPadMapping.matchingPorts(qualifier: qualifier, devices: wii) {
      write(SteamPadMapping.wiiControls, port: port, gamecube: false)
    }
  }

  private func write(_ controls: [SteamPadMapping.Control], port: Int, gamecube: Bool) {
    for control in controls {
      let current: [String] = gamecube
        ? TVControllerMappingBridge.padControlExpressions(forGroup: port, group: control.group) as [String]
        : TVControllerMappingBridge.wiimoteControlExpressions(forGroup: port, group: control.group) as [String]
      guard control.index < current.count, current[control.index] != control.expression else { continue }
      if gamecube {
        TVControllerMappingBridge.setPadControlExpressionForPort(
          port, group: control.group, index: control.index, expression: control.expression)
      } else {
        TVControllerMappingBridge.setWiimoteControlExpressionFor(
          port, group: control.group, index: control.index, expression: control.expression)
      }
      fileLog.info("[INPUT] Steam Controller port \(port) \(gamecube ? "GameCube" : "Wii") control \(control.group)/\(control.index) = \(control.expression)")
    }
  }

  private struct AuxKey: Hashable {
    var controllerID: Int
    var button: Int
  }
}

/// Hidden `GCVirtualController` for the elements Apple actually accepts.
/// Axes are passed through as -1...1 (0 at rest). The D-pad is not an element.
private final class SteamVirtualPad {
  var onControllerChange: (() -> Void)?
  private(set) var controller: GCController?
  private var virtual: GCVirtualController?
  private var connecting = false
  private var pendingFace = SteamPadMapping.Face.released
  private var pendingAxes = SteamPadMapping.Axes.center

  private static let elements: [String] = [
    GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY,
    GCInputLeftShoulder, GCInputRightShoulder,
    GCInputLeftTrigger, GCInputRightTrigger,
    GCInputLeftThumbstick, GCInputRightThumbstick,
  ]

  func apply(face: SteamPadMapping.Face, axes: SteamPadMapping.Axes) {
    pendingFace = face
    pendingAxes = axes
    if virtual == nil, !connecting {
      connect()
    }
    push(face, axes)
  }

  func shutdown() {
    push(.released, .center)
    virtual?.disconnect()
    virtual = nil
    controller = nil
    connecting = false
    onControllerChange?()
  }

  private func connect() {
    let configuration = GCVirtualController.Configuration()
    configuration.elements = Set(Self.elements)
    let created = GCVirtualController(configuration: configuration)
    virtual = created
    connecting = true
    hideElements(on: created)
    created.connect { [weak self] error in
      DispatchQueue.main.async {
        guard let self, self.virtual === created else { return }
        self.connecting = false
        if error != nil {
          fileLog.error("[INPUT] Steam virtual gamepad failed: \(String(describing: error))")
          self.virtual = nil
          self.controller = nil
          return
        }
        self.hideElements(on: created)
        self.controller = created.controller
        fileLog.info("[INPUT] Steam virtual gamepad connected (\(created.controller?.vendorName ?? "gamepad"))")
        self.push(self.pendingFace, self.pendingAxes)
        self.onControllerChange?()
      }
    }
  }

  private func hideElements(on virtual: GCVirtualController) {
    for name in Self.elements {
      virtual.updateConfiguration(forElement: name) { element in
        element.isHidden = true
        return element
      }
    }
  }

  private func push(_ face: SteamPadMapping.Face, _ axes: SteamPadMapping.Axes) {
    guard let virtual, !connecting else { return }
    func hold(_ down: Bool, _ name: String) {
      virtual.setValue(down ? 1 : 0, forButtonElement: name)
    }
    hold(face.a, GCInputButtonA)
    hold(face.b, GCInputButtonB)
    hold(face.x, GCInputButtonX)
    hold(face.y, GCInputButtonY)
    hold(face.leftBumper, GCInputLeftShoulder)
    hold(face.rightBumper, GCInputRightShoulder)
    virtual.setValue(CGFloat(axes.leftTrigger), forButtonElement: GCInputLeftTrigger)
    virtual.setValue(CGFloat(axes.rightTrigger), forButtonElement: GCInputRightTrigger)
    virtual.setPosition(CGPoint(x: CGFloat(axes.leftX), y: CGFloat(axes.leftY)),
                        forDirectionPadElement: GCInputLeftThumbstick)
    virtual.setPosition(CGPoint(x: CGFloat(axes.rightX), y: CGFloat(axes.rightY)),
                        forDirectionPadElement: GCInputRightThumbstick)
  }
}
#endif
