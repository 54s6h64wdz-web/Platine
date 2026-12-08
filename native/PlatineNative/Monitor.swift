// Moniteur de performances (Paramètres) : processeur et mémoire de l'app, chaque seconde
import SwiftUI
import Combine
import Darwin
import QuartzCore

/// Compte les images réellement affichées par seconde
final class FPSCounter: NSObject {
    private var link: CADisplayLink?
    private var frames = 0
    private var start: CFTimeInterval = 0
    private(set) var fps = 0
    override init() {
        super.init()
        let l = CADisplayLink(target: self, selector: #selector(step(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }
    @objc private func step(_ l: CADisplayLink) {
        if start == 0 { start = l.timestamp }
        frames += 1
        if l.timestamp - start >= 1 { fps = Int((Double(frames) / (l.timestamp - start)).rounded()); frames = 0; start = l.timestamp }
    }
    func stop() { link?.invalidate(); link = nil }
}

struct MonitorOverlay: View {
    @State private var fpsCounter = FPSCounter()
    @State private var text = "…"
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold).monospaced())
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.black.opacity(0.7), in: Capsule())
            .foregroundStyle(.white)
            .onReceive(timer) { _ in text = "\(fpsCounter.fps) i/s · CPU \(Int(Self.cpu().rounded())) % · \(Int(Self.memMB().rounded())) Mo" }
            .onDisappear { fpsCounter.stop() }
            .allowsHitTesting(false)
    }
    /// Charge processeur de l'app (somme des fils, 100 % = un cœur)
    static func cpu() -> Double {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let threads = list else { return 0 }
        var total = 0.0
        for i in 0..<Int(count) {
            var info = thread_basic_info()
            var n = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(threads[i], thread_flavor_t(THREAD_BASIC_INFO), $0, &n) } }
            if r == KERN_SUCCESS && info.flags & TH_FLAGS_IDLE == 0 { total += Double(info.cpu_usage) / Double(TH_USAGE_SCALE) * 100 }
        }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: threads)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        return total
    }
    /// Mémoire utilisée par l'app (Mo)
    static func memMB() -> Double {
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}
