#if os(macOS)
import Darwin

/// What the game session needs to know about running processes, asked to the
/// system directly: inside the App Sandbox `ps` cannot be started.
enum ProcessInspector {
    /// The children of a process, their children and so on.
    static func descendants(of root: pid_t) -> [pid_t] {
        var childrenByParent: [pid_t: [pid_t]] = [:]
        for process in processes() {
            childrenByParent[process.kp_eproc.e_ppid, default: []].append(process.kp_proc.p_pid)
        }
        var result: [pid_t] = []
        var seen: Set<pid_t> = [root]
        var pending = childrenByParent[root] ?? []
        while let process = pending.popLast() {
            guard seen.insert(process).inserted else { continue }
            result.append(process)
            pending.append(contentsOf: childrenByParent[process] ?? [])
        }
        return result
    }

    /// What this app uses of one processor right now, as `ps` counts it.
    static func currentProcessCPUPercent() -> Double {
        var threads: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS, let threads else { return 0 }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, threads[index]) }
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: threads)),
                vm_size_t(Int(count) * MemoryLayout<thread_act_t>.stride)
            )
        }
        var usage = 0
        for index in 0..<Int(count) {
            var info = thread_basic_info()
            var size = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    thread_info(threads[index], thread_flavor_t(THREAD_BASIC_INFO), $0, &size)
                }
            }
            if result == KERN_SUCCESS, info.flags & TH_FLAGS_IDLE == 0 { usage += Int(info.cpu_usage) }
        }
        return Double(usage) * 100 / Double(TH_USAGE_SCALE)
    }

    private static func processes() -> [kinfo_proc] {
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        let stride = MemoryLayout<kinfo_proc>.stride
        // The list can grow between the two calls: leave room and try again.
        for _ in 0..<4 {
            var size = 0
            guard sysctl(&query, UInt32(query.count), nil, &size, nil, 0) == 0 else { return [] }
            var list = [kinfo_proc](repeating: kinfo_proc(), count: size / stride + 64)
            size = list.count * stride
            if sysctl(&query, UInt32(query.count), &list, &size, nil, 0) == 0 {
                return Array(list.prefix(size / stride))
            }
            guard errno == ENOMEM else { return [] }
        }
        return []
    }
}
#endif
