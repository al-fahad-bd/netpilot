# Phase 1: root test plan (acceptance gate for Phase 2+)

You need:
- The Mac mini with Internet Sharing on.
- Two client devices (A and B) on the hotspot.
- A way to measure throughput on the clients, such as speed.cloudflare.com or fast.com, or `iperf3` against a server on the internet.

Every step is reversible. At any point, `sudo $B restore` removes everything the tool created.

```bash
cd netpilot/native
swift build -c release
B=$PWD/.build/release/hotspotctl
$B clients                 # note the IPs of A and B
```

Record the results in the table at the bottom. **Do not start Phase 3/4 until T1–T9 pass.**

## T0: Feasibility probe (read-only)
```bash
sudo $B probe > /tmp/hm-probe-before.txt; cat /tmp/hm-probe-before.txt
```
Record:
- pf `Status` (Enabled or Disabled).
- Who holds enable references.
- Which `com.apple/*` anchors exist, which answers Q2 (does Internet Sharing use pf?).
- Whether any dummynet pipes already exist.

## T1: Baseline
Run the speed test on A and B with **no** rules loaded. Repeat 3 times and note the median down/up.

## T2: Download + upload limit on A
```bash
sudo $B limit <A-ip> --down 5M --up 2M --name "Dev A"     # expect: VERIFIED, exit 0
sudo $B monitor                                           # leave running in a 2nd terminal
```
Speed-test A. **Pass:** download is 4.5–5.2 Mbps and upload is 1.8–2.1 Mbps. The monitor shows A's rates near the limits and non-zero drops on the limited direction.

**If upload is limited but download is not (Q1):**
1. Check the monitor. Does A's download pipe byte counter stay at 0 under load? If so, PF never sees the packets leaving the bridge.
2. Try hooking the member interface instead:
   ```bash
   sudo $B hook --down ap1
   ```
   Then speed-test again.
3. Last resort, test only:
   ```bash
   sudo sysctl net.link.bridge.output_skip_filters=0
   ```
   Then re-test. **Revert afterwards** with `sudo sysctl net.link.bridge.output_skip_filters=1`.
4. Record which variant worked.

## T3: Independent limits
```bash
sudo $B limit <B-ip> --down 3M --up 1M --name "Dev B"
```
Speed-test A and B **at the same time**. **Pass:** each respects its own limit, and the two limits don't add up into a shared pool.

## T4: Remove a limit
```bash
sudo $B unlimit <A-ip>
```
**Pass:** A returns to within ~5% of its T1 baseline. This answers Q4, the `bw 0` overhead.

## T5: Block
Start a long download or video on B, then:
```bash
sudo $B block <B-ip>
```
**Pass:**
- B's internet stops within ~2 s, **including the flow that was already running** (Q5).
- B still gets DHCP and can `ping 192.168.2.1`.
- A and the Mac itself are unaffected.
- `$B clients` still lists B.

## T6: Unblock
```bash
sudo $B unblock <B-ip>
```
**Pass:** B regains internet within a few seconds.

## T7: IP change and IPv6
On B, "forget network" and rejoin (or renew the DHCP lease), then:
```bash
sudo $B verify      # may report a table mismatch if B's IP changed
sudo $B refresh     # expect VERIFIED, and the limit applies to the new IP
```
Also note whether B can reach any IPv6 internet site (test-ipv6.com). That answers Q6.

## T8: Sharing toggle and sleep
Turn Internet Sharing off and back on in System Settings, then run `sudo $B verify`. Do the same after sleep/wake.

Record:
- Whether the anchor survived (Q3).
- Whether the interface is still `bridge100` (Q7).

`sudo $B apply` must bring it back to VERIFIED.

## T9: Reboot
Reboot, then run `sudo $B verify`. It is expected to report NOT VERIFIED, because the kernel forgets pf/dummynet state. That proves the Phase 5 daemon must re-apply at boot. Then:
```bash
sudo $B apply       # expect VERIFIED, and the limits work again
```

## T10: Restore
```bash
sudo $B restore
sudo $B probe > /tmp/hm-probe-after.txt
diff /tmp/hm-probe-before.txt /tmp/hm-probe-after.txt
```
**Pass:**
- Our anchor is empty and no pipes in 40000–41999 remain.
- The pf enable status and references are back to what T0 showed.
- Internet Sharing still works for every client.
- The Mac's own internet still works.

## Results

| Test | Result | Measured | Notes |
|---|---|---|---|
| T0 probe | | | pf status / anchors: |
| T1 baseline | | A: ↓ / ↑   B: ↓ / ↑ | |
| T2 limit A 5/2 | | ↓ / ↑ | download hook used: |
| T3 independent | | A: ↓ / ↑   B: ↓ / ↑ | |
| T4 unlimit | | ↓ / ↑ | |
| T5 block | | time to cut: | existing flow killed? |
| T6 unblock | | | |
| T7 IP change / IPv6 | | | |
| T8 toggle / sleep | | | anchor survived? iface name? |
| T9 reboot | | | |
| T10 restore | | | |
