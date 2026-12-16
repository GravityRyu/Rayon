//
//  FreeBSDMonitorTests.swift
//  MachineStatusTests
//

@testable import MachineStatus
import Testing

struct FreeBSDMonitorTests {
    @Test
    func samplesFreeBSDHostWithoutProcfs() throws {
        let sampler = ServerStatusSampler()
        let before = """
        <<<RAYON-SECTION:platform>>>
        FreeBSD
        <<<RAYON-SECTION:cpu>>>
        kern.cp_time: 100 20 30 10 840
        kern.cp_times: 70 10 20 10 390 0 0 0 0 0 30 10 10 0 450
        <<<RAYON-SECTION:net>>>
        Name Mtu Network Address Ipkts Ierrs Idrop Ibytes Opkts Oerrs Obytes Coll
        vtnet0 1500 <Link#1> 58:9c:fc:00:00:01 20 0 0 2000 10 0 1000 0
        lo0 16384 <Link#2> 5 0 0 100 5 0 100 0
        <<<RAYON-SECTION:hostname>>>
        bsd-guest
        <<<RAYON-SECTION:os-release>>>
        FreeBSD 15.0-RELEASE
        """

        #expect(sampler.read(before, graphicsOutput: nil, clientClock: 5) == .baseline)

        let after = """
        <<<RAYON-SECTION:platform>>>
        FreeBSD
        <<<RAYON-SECTION:uptime>>>
        1000
        { sec = 750, usec = 0 } Sat Oct 17 21:39:26 2026
        <<<RAYON-SECTION:cpu>>>
        kern.cp_time: 140 25 65 30 940
        kern.cp_times: 100 15 40 20 425 0 0 0 0 0 40 10 25 10 515
        <<<RAYON-SECTION:mem>>>
        hw.physmem: 1073741824
        hw.pagesize: 4096
        vm.stats.vm.v_free_count: 4096
        vm.stats.vm.v_inactive_count: 2048
        Device      1K-blocks   Used    Avail Capacity
        /dev/vtbd0p3   262144  65536   196608    25%
        /dev/vtbd1p1   262144      0   262144     0%
        Total         524288  65536   458752    12%
        <<<RAYON-SECTION:net>>>
        Name Mtu Network Address Ipkts Ierrs Idrop Ibytes Opkts Oerrs Obytes Coll
        vtnet0 1500 <Link#1> 58:9c:fc:00:00:01 40 0 0 2600 20 0 1300 0
        vtnet0 1500 10.0.2.0/24 10.0.2.15 40 - - 5000 20 - 5000 -
        lo0 16384 <Link#2> 6 0 0 110 6 0 110 0
        <<<RAYON-SECTION:df>>>
        Filesystem   1024-blocks  Used   Avail Capacity Mounted on
        zroot/ROOT/default  262144  65536  196608  25% /
        <<<RAYON-SECTION:process-states>>>
        R+
        Ss
        I
        <<<RAYON-SECTION:loadavg>>>
        { 0.25 0.50 0.75 }
        <<<RAYON-SECTION:procs-cpu>>>
        PID USER %CPU %MEM RSS COMMAND
        102 root 2.5 1.5 8192 nginx
        <<<RAYON-SECTION:procs-mem>>>
        PID USER %CPU %MEM RSS COMMAND
        102 root 2.5 1.5 8192 nginx
        """
        guard case let .status(status) = sampler.read(after, graphicsOutput: nil, clientClock: 7) else {
            Issue.record("Expected a FreeBSD status after the baseline")
            return
        }
        #expect(status.processor.summary.sumUsed == 50)
        #expect(status.processor.summary.sumSystem == 27.5)
        #expect(status.processor.cores.map(\.name) == ["cpu0", "cpu2"])
        #expect(status.memory.memTotal == 1048576)
        #expect(status.memory.memFree == 16384)
        #expect(status.memory.memCached == 8192)
        #expect(status.memory.swapTotal == 524288)
        #expect(status.memory.swapFree == 458752)
        #expect(status.network.elements.first { $0.device == "vtnet0" }?.rxBytesPerSec == 300)
        #expect(status.network.elements.first { $0.device == "lo0" }?.txBytesPerSec == 5)
        #expect(status.fileSystem.elements.first?.mountPoint == "/")
        #expect(status.system.hostname == "bsd-guest")
        #expect(status.system.releaseName == "FreeBSD 15.0-RELEASE")
        #expect(status.system.uptimeSec == 250)
        #expect(status.system.runningProcs == 1)
        #expect(status.system.totalProcs == 3)
        #expect(status.system.load5 == 0.50)
        #expect(status.processes.byCPU.first?.command == "nginx")
        #expect(status.processes.byMemory.first?.residentKB == 8192)
    }

    @Test
    func handlesMissingSwapAndMalformedCPUCounters() {
        #expect(ProcParsers.parseFreeBSDMemory("hw.pagesize: 4096").swapTotal == 0)
        let badCPU = ProcParsers.parseFreeBSDCPU("kern.cp_time: 1 2 invalid 4 5\nkern.cp_times: 1 2 3 4")
        #expect(badCPU.summary == nil)
        #expect(badCPU.cores.isEmpty)
    }
}
