//
//  FreeBSDParsers.swift
//  MachineStatus
//

extension ProcParsers {
    /// FreeBSD reports five tick counters per CPU in the order user,
    /// nice, system, interrupt, idle. Interrupt handling is kernel work.
    static func parseFreeBSDCPU(_ raw: String) -> ProcStat {
        var summary: ServerStatus.ProcessInfoElement?
        var cores = [String: ServerStatus.ProcessInfoElement]()
        for line in raw.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            let values = fields.dropFirst().compactMap { UInt64($0) }
            guard !values.isEmpty, values.count == fields.count - 1, values.count.isMultiple(of: 5) else {
                continue
            }
            func row(at index: Int) -> ServerStatus.ProcessInfoElement {
                .init(
                    user: values[index],
                    nice: values[index + 1],
                    system: values[index + 2] + values[index + 3],
                    idle: values[index + 4]
                )
            }
            switch fields.first {
            case "kern.cp_time:" where values.count == 5:
                summary = row(at: 0)
            case "kern.cp_times:":
                for index in stride(from: 0, to: values.count, by: 5) {
                    // A kernel slot for an absent CPU has all zero counters.
                    guard values[index ..< index + 5].contains(where: { $0 != 0 }) else { continue }
                    cores["cpu\(index / 5)"] = row(at: index)
                }
            default:
                continue
            }
        }
        return (summary, cores)
    }

    static func parseFreeBSDMemory(_ raw: String) -> ServerStatus.MemoryInfo {
        var stats = [Substring: Double]()
        var swapTotal = 0.0
        var swapFree = 0.0
        for line in raw.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            if fields.count == 2, fields[0].hasSuffix(":"), let value = UInt64(fields[1]) {
                stats[fields[0]] = Double(value)
            } else if fields.count >= 5, fields[0] != "Total",
                      let total = UInt64(fields[1]), let free = UInt64(fields[3])
            {
                // swapinfo prints device rows in KiB and repeats their sum
                // as Total when there is more than one device.
                swapTotal += Double(total)
                swapFree += Double(free)
            }
        }
        let kibibytesPerPage = (stats["hw.pagesize:"] ?? 0) / 1024
        return .init(
            total: (stats["hw.physmem:"] ?? 0) / 1024,
            free: (stats["vm.stats.vm.v_free_count:"] ?? 0) * kibibytesPerPage,
            buffers: 0,
            cached: (stats["vm.stats.vm.v_inactive_count:"] ?? 0) * kibibytesPerPage,
            swapTotal: swapTotal,
            swapFree: swapFree
        )
    }
}
