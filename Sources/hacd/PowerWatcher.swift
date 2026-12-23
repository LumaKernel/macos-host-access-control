import Foundation
import IOKit
import IOKit.pwr_mgt

/// スリープと復帰を IOKit の電源通知で受け取る。
/// willSleep は眠る前に同期で呼び、終わってから眠ってよいと返す（ここで遮断ルールを入れ終える）。
final class PowerWatcher {
    private let willSleep: () -> Void
    private let didWake: () -> Void
    private var rootPort: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var port: IONotificationPortRef?

    init(willSleep: @escaping () -> Void, didWake: @escaping () -> Void) {
        self.willSleep = willSleep
        self.didWake = didWake
    }

    func start() {
        let callback: IOServiceInterestCallback = { refcon, _, messageType, argument in
            guard let refcon else { return }
            Unmanaged<PowerWatcher>.fromOpaque(refcon).takeUnretainedValue().handle(messageType, argument)
        }
        rootPort = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &port, callback, &notifier)
        guard rootPort != 0, let port else {
            FileHandle.standardError.write(Data("スリープの通知を受け取れません（IORegisterForSystemPower に失敗）\n".utf8))
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
    }

    // IOMessage.h の kIOMessage* は C のマクロで Swift から見えないので、同じ式で作る。
    // iokit_common_msg(m) = sys_iokit(err_system(0x38) = 0x38 << 26) | sub_iokit_common(0) | m
    static func iokitCommonMessage(_ message: UInt32) -> UInt32 { (0x38 << 26) | message }
    static let canSystemSleep = iokitCommonMessage(0x270)
    static let systemWillSleep = iokitCommonMessage(0x280)
    static let systemHasPoweredOn = iokitCommonMessage(0x300)

    private func handle(_ messageType: natural_t, _ argument: UnsafeMutableRawPointer?) {
        let notificationID = Int(bitPattern: argument)
        switch messageType {
        case PowerWatcher.canSystemSleep:
            // アイドルスリープの問い合わせ。止める理由はないので許可する。
            IOAllowPowerChange(rootPort, notificationID)
        case PowerWatcher.systemWillSleep:
            willSleep()
            IOAllowPowerChange(rootPort, notificationID)
        case PowerWatcher.systemHasPoweredOn:
            didWake()
        default:
            break
        }
    }
}
