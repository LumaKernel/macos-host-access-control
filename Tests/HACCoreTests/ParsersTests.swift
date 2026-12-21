import Foundation
import Testing
@testable import HACCore

@Suite("Parsers")
struct ParsersTests {
    @Test("route -n get default")
    func route() {
        let out = """
           route to: default
        destination: default
               mask: default
            gateway: 192.168.1.1
          interface: en0
              flags: <UP,GATEWAY,DONE,STATIC,PRCLONING,GLOBAL>
        """
        #expect(Parsers.defaultRoute(out) == .init(gateway: "192.168.1.1", interface: "en0"))
        #expect(Parsers.defaultRoute("route: writing to routing socket: not in table") == .init(gateway: nil, interface: nil))
    }

    @Test("arp: ゼロ埋めして正規化、エントリなしは nil")
    func arp() {
        #expect(Parsers.arpMAC("? (192.168.1.1) at 0:11:22:3:4:5 on en0 ifscope [ethernet]") == "00:11:22:03:04:05")
        #expect(Parsers.arpMAC("192.168.1.1 (192.168.1.1) -- no entry") == nil)
        #expect(Parsers.arpMAC("? (192.168.1.1) at (incomplete) on en0 ifscope [ethernet]") == nil)
    }

    @Test("ndp と EUI-64")
    func ipv6() {
        let ndp = """
        Neighbor                                Linklayer Address  Netif Expire    St Flgs Prbs
        fe80::211:22ff:fe33:4455%en0           00:11:22:33:44:55    en0 23h59m58s S  R
        """
        #expect(Parsers.ndpMAC(ndp, neighbor: "fe80::211:22ff:fe33:4455%en0") == "00:11:22:33:44:55")
        #expect(Parsers.macFromEUI64("fe80::211:22ff:fe33:4455%en0") == "00:11:22:33:44:55")
        #expect(Parsers.macFromEUI64("fe80::1c2b:3a4d:5e6f:7081") == nil)
    }

    @Test("lsof -F pcn: プロセスごとにまとめ、重複を畳む")
    func lsof() {
        let out = "p1095\ncrapportd\nf10\nn*:62005\nf13\nn*:62005\np2000\ncnode\nf20\nn127.0.0.1:5173\nf21\nn[::1]:5173\np3000\ncnode\nf3\nn192.168.1.5:3000\n"
        let ls = Parsers.lsofListeners(out)
        #expect(ls == [
            Listener(pid: 3000, command: "node", address: "192.168.1.5", port: 3000),
            Listener(pid: 2000, command: "node", address: "127.0.0.1", port: 5173),
            Listener(pid: 2000, command: "node", address: "[::1]", port: 5173),
            Listener(pid: 1095, command: "rapportd", address: "*", port: 62005),
        ])
        #expect(ls.filter(\.isExposed).map(\.port) == [3000, 62005])
    }

    @Test("pfctl の出力")
    func pfctl() {
        #expect(Parsers.pfToken("No ALTQ support in kernel\nALTQ related functions disabled\npf enabled\nToken : 7290352184529") == "7290352184529")
        #expect(Parsers.pfToken("pfctl: /dev/pf: Permission denied") == nil)
        #expect(Parsers.pfEnabled("Status: Enabled for 0 days 00:01:02           Debug: Urgent"))
        #expect(!Parsers.pfEnabled("Status: Disabled"))
        #expect(Parsers.hasAppleAnchorPoint("scrub-anchor \"com.apple/*\" all fragment reassemble\nanchor \"com.apple/*\" all"))
        let verbose = """
        pass in quick on lo0 all flags S/SA keep state
          [ Evaluations: 10        Packets: 4         Bytes: 240         States: 0     ]
        block drop in quick proto tcp all flags S/SA
          [ Evaluations: 50        Packets: 12        Bytes: 720         States: 0     ]
        """
        #expect(Parsers.ruleCounters(verbose).map(\.packets) == [4, 12])
    }

    @Test("時間とポートの指定")
    func durationsAndPorts() {
        #expect(Parsers.duration("10m") == 600)
        #expect(Parsers.duration("1h") == 3600)
        #expect(Parsers.duration("30s") == 30)
        #expect(Parsers.duration("5") == 300)
        #expect(Parsers.duration("25h") == nil)
        #expect(Parsers.duration("abc") == nil)
        #expect(PortRange.parseList("5173,3000-3010") == [PortRange(5173), PortRange(3000, 3010)])
        #expect(PortRange.parseList("5173,x") == nil)
        #expect(PortRange.parse("70000") == nil)
        #expect(PortRange.parse("10-1") == nil)
    }

    @Test("MAC と CIDR の検証")
    func validation() {
        #expect(MAC.normalize("AA-BB-CC-0-1-2") == "aa:bb:cc:00:01:02")
        #expect(MAC.normalize("aa:bb:cc") == nil)
        #expect(Validation.isCIDR("10.0.0.0/8"))
        #expect(Validation.isCIDR("fd7a:115c:a1e0::/48"))
        #expect(!Validation.isCIDR("10.0.0.0/33"))
        #expect(!Validation.isCIDR("any"))
        #expect(Validation.isInterfaceName("utun"))
        #expect(!Validation.isInterfaceName("en0 all"))
    }
}
