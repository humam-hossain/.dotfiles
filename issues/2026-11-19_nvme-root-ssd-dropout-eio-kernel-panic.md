# Hardware Incident & Root Cause Analysis: Root NVMe SSD Dropping Off the Bus (I/O-Error Shutdown + Kernel Panic)

**Date**: 2026-11-19  
**System**: Gigabyte B660M AORUS ELITE DDR4 / Intel Core i5-13500  
**OS**: Arch Linux (Kernel `7.3.4-arch1-2` / systemd-boot / ext4 root / Hyprland)  
**Devices Involved**:  
- **Root drive (affected)**: Samsung SSD 980 1TB. DRAM-less (uses a 64 MiB Host Memory Buffer), firmware `3B4QFXO7`, PCI `0000:02:00.0` behind PCH root port `00:1a.0`. Holds `p1` vfat `/boot` (2G) and `p2` ext4 `/` (929.5G).
- **Second drive (not affected)**: Samsung PM9A1 `MZVL2512HCJQ-00B00`, firmware `GXA7601Q`, PCI `0000:01:00.0` behind CPU root port `00:06.0`. Holds Windows (NTFS, mounted at `/mnt/windows`).

**Status**: 🛠️ Mitigated & Monitoring. NVMe APST disabled, TRIM enabled, panic-log capture turned on. The firmware is already the latest. Whether this fixed the problem will be checked on or after 2026-11-26.

> **Note**: the kernel's `nvme0`/`nvme1` names swap between boots on this machine. On 2026-11-18/19 the 980 was `nvme0`; after the 17:29 reboot it was `nvme1`. Identify drives by model (`lsblk -o NAME,MODEL`) or `/dev/disk/by-id/`, never by number.

---

## 1. Executive Summary & Reported Symptoms

Two screens were photographed during one failure:

1. **A shutdown that failed everywhere.** Almost every unit failed with `Failed to spawn executor: Input/output error`. Every unmount and swap deactivation failed, including `/boot`.
2. **A blue panic screen with a large QR code.** This is Arch's `drm_panic` screen, shown when the kernel panics.

The investigation found:

- **The root SSD (Samsung 980) dropped off the PCIe bus while the system was running.** After that, every read from `/` returned `EIO`. systemd could not start any helper process, so the shutdown failed and the kernel panicked.
- **The journal holds no record of the failure.** It is stored on the disk that disappeared, so the kernel's NVMe errors were never written.
- **The problem is long-standing.** 44 of 336 boots since 2026-06-15 (13%) end abruptly the same way.
- **The flash itself is healthy.** SMART shows 0 media errors and 3% wear. The drive's own error log is empty.
- **Most likely trigger:** NVMe Autonomous Power State Transitions (APST). The kernel allowed the drive to drop into its deepest idle state, PS4 (9 ms exit latency). A drive that fails to come back from that state disappears from the bus.
- **Contributing factor:** TRIM had never run. The filesystem used 401G, but the drive saw 940 GB as in use. A nearly "full" DRAM-less drive spends a lot of time on garbage collection and can stall long enough for the kernel to time out and reset it.

---

## 2. Chronological Incident Timeline

| Timestamp | Component | Event | Impact |
|:---|:---|:---|:---|
| **2026-06-15 → 11-19** | Journal | 44 of 336 boots end with no shutdown entries | Recurring silent failure |
| **11-15 19:37:30** | Journal | Boot ends abruptly during routine background activity | Drop (suspected) |
| **11-18 11:59:57** | Journal | Boot ends abruptly | Drop (suspected) |
| **11-18 17:38:20** | Journal | Boot ends abruptly. The next boot reports `user-1000.journal corrupted or uncleanly shut down` | Drop (suspected) |
| **11-19 13:27:33** | Kernel | Boot starts; the 980 enumerates as `nvme0` | Normal |
| **11-19 17:18:53** | Journal | Last entry written: a routine `greeclimate` scan. Nothing after this reaches the disk | **Drive gone** |
| **~17:19 – 17:29** | systemd / console | Shutdown fails: `Failed to spawn executor: Input/output error` on every unit; `/boot`, FUSE mounts, `/tmp` and swap all fail to unmount | Shutdown cannot finish |
| **~17:19 – 17:29** | Kernel | `drm_panic` blue QR screen | **Kernel panic** |
| **17:29:16** | systemd-fsck | Next boot. fsck clears orphaned inodes on `/dev/nvme1n1p2` | Unclean stop confirmed |
| **17:40** | smartctl | SMART read: flash healthy, error log empty | Media failure ruled out |
| **17:40 – 17:50** | fstrim | `fstrim -v /` frees 372.6 GiB; `fstrim.timer` enabled | Drive's apparent fill drops from ~94% |
| **17:50:56** | Kernel | Boot with `nvme_core.default_ps_max_latency_us=0 pcie_aspm=off efi_pstore.pstore_disable=0` | APST off; side effect found (§5.4) |
| **17:57:46** | Kernel | Boot after removing `pcie_aspm=off`. `_OSC: OS now controls [PCIeHotplug SHPCHotplug PME AER PCIeCapability LTR DPC]` | Final configuration |
| **17:59:53 → 18:12:37** | Windows | Samsung Magician 9.0.2 reports `3B4QFXO7` as the latest firmware | No firmware update exists |

---

## 3. Log Evidence & Analysis

### A. The Shutdown Screen: The Root Filesystem Was Unreadable

Partial transcription from the photo:

```text
systemd[1]: systemd-binfmt.service: Failed to spawn executor: Input/output error
systemd[1]: systemd-random-seed.service: Failed to spawn executor: Input/output error
systemd[1]: systemd-update-utmp.service: Failed to spawn executor: Input/output error
systemd[1]: boot.mount: Failed to spawn executor: Input/output error
[FAILED] Failed unmounting /boot.
[FAILED] Failed unmounting /home/pera/GoogleDrive/...      (rclone FUSE mounts)
[FAILED] Failed unmounting /run/docker/netns/default.
[FAILED] Failed unmounting /run/user/1000.
[FAILED] Failed unmounting Temporary Directory /tmp.
systemd[1]: dev-zram0.swap: Failed to spawn executor: Input/output error
[FAILED] Failed deactivating swap /dev/disk/by-diskseq/4.
```

- To start any unit, systemd (PID 1) forks and then executes `/usr/lib/systemd/systemd-executor` from `/`.
- `EIO` (`Input/output error`) is a block-layer error: the kernel could not read that file from the disk.
- It failed for every unit, including the unmount of `/boot`, which is on the same drive. So the whole drive was unreachable, not one corrupt file or one damaged filesystem.

### B. The Panic Screen: Arch's `drm_panic` QR Code

The Arch kernel draws a QR code on a blue background when it panics:

```text
CONFIG_DRM_PANIC=y
CONFIG_DRM_PANIC_BACKGROUND_COLOR=0x0000aa
CONFIG_DRM_PANIC_SCREEN="qr_code"
CONFIG_DRM_PANIC_SCREEN_QR_CODE_URL="https://panic.archlinux.org/panic_report#"
CONFIG_DRM_PANIC_SCREEN_QR_VERSION=40
```

- The QR code holds the compressed kernel log at the moment of the panic.
- Scanning it with a phone opens `panic.archlinux.org`, which shows the full trace.
- The photo could not be decoded. `zbarimg` failed on the 563×1000 image: a version 40 QR code is 177×177 modules, and it covered only about 330 px of the photo, under 2 px per module.
- **The exact panic reason is therefore not confirmed.** The most likely cause: PID 1 needed a page of its own binary that the dead disk could not supply, died (`SIGBUS`), and the kernel panicked with `Attempted to kill init!`.

### C. Why the Journal Is Silent

- `/var/log/journal` is on the root SSD. Once the drive disappeared, nothing more could be written.
- In every abrupt boot, the last entries are ordinary background activity: `greeclimate` scans, the weather fetcher, the dotfiles-capture timer.
- No kernel `nvme`, AER, `EXT4-fs error` or `I/O error` lines exist for the root drive in any boot. The only I/O errors logged are from `sr0`, the optical drive, at every boot, and they are unrelated.

### D. Recurrence: Abrupt Boot Endings per Month

A boot counts as "abrupt" when its last 300 journal lines contain none of these: `Journal stopped`, `Reached target System Shutdown`, a `Power-Off`/`Reboot` target, or journald's `Received SIGTERM`.

| Month (2026) | Abrupt endings |
|:---|:---|
| June (from 06-15, when the journal starts) | 6 |
| July | 5 |
| August | 12 |
| September | 11 |
| October | 5 |
| November (to 11-19) | 5 (3 of them on 11-18/19) |
| **Total** | **44 of 336 boots** |

This check cannot tell a drive drop from a power cut or a manual hard reset. Only the 2026-11-19 event is confirmed as a drive drop, because the system kept running and reported `EIO`.

### E. SMART / Health Data (`smartctl -a`, `nvme error-log`)

| Attribute | Value | Meaning |
|:---|:---|:---|
| Critical Warning | `0x00` | No active warning |
| Available Spare | 100% (threshold 10%) | No blocks retired |
| Percentage Used | 3% | Flash nearly unworn |
| Data Units Written | 22.1 TB | Light use |
| Media and Data Integrity Errors | 0 | No uncorrectable read or write errors |
| Error Information Log Entries | 0 (all 64 entries empty) | The drive never recorded a failed command |
| Warning / Critical Temp Time | 0 / 0 minutes | Never overheated (38 °C / 48 °C at idle) |
| Power On Hours | 1,889 | |
| Power Cycles | 2,393 | More cycles than hours (see below) |
| Unsafe Shutdowns | 202 | Power removed or link lost without a clean shutdown |

- **The flash is healthy.** Wear, spare blocks, media errors and temperature are all clean.
- **The empty error log fits a bus or power-state drop.** When the PCIe link or controller disappears, the host's commands time out and the drive never sees them fail, so it logs nothing.
- **Open question:** 2,393 power cycles over 1,889 hours is high for a desktop, and the journal shows 0 suspends. The count may come from before this machine (the drive's lifetime counters predate the June 2026 journal), or it may include link resets. It is unexplained.

### F. NVMe Power States and APST

```text
St Op     Max   Active     Idle   RL RT WL WT  Ent_Lat  Ex_Lat
 0 +     5.24W       -        -    0  0  0  0        0       0
 1 +     4.49W       -        -    1  1  1  1        0       0
 2 +     2.19W       -        -    2  2  2  2        0     500
 3 -   0.0500W       -        -    3  3  3  3      210    1200
 4 -   0.0050W       -        -    4  4  4  4     1000    9000
```

- `nvme_core.default_ps_max_latency_us` was at the default of `100000` µs.
- The kernel only lets APST use a power state whose entry plus exit latency is within that limit:
  - PS3: 210 + 1200 = 1,410 µs, allowed.
  - PS4: 1000 + 9000 = 10,000 µs, allowed.
- So whenever the drive sat idle, it dropped into PS4.
- Failing to wake from deep APST states is the most common way consumer NVMe drives, including Samsung's DRAM-less models, disappear on Linux.
- It also fits the pattern: every abrupt boot ended during light, mostly idle background activity, not under heavy I/O.

### G. TRIM Had Never Run

```text
$ df -h /
/dev/nvme1n1p2  914G  401G  471G  46% /

$ systemctl is-enabled fstrim.timer
disabled

Namespace 1 Utilization:  940,830,105,600 [940 GB]   (from smartctl)
```

- Nothing ever told the drive which blocks were free:
  - `fstrim.timer` was disabled. It is not enabled by default on Arch.
  - `/` is not in `/etc/fstab` and is mounted with `rw` only, so there is no `discard` option.
- As a result, the drive treated about 94% of its space as live data while the filesystem used only 46%.
- On a DRAM-less drive with a small Host Memory Buffer, that leaves very little free space for garbage collection. Long internal stalls become likely.
- If a stall lasts longer than the kernel's NVMe I/O timeout, the kernel resets the controller. If the reset fails, the device is removed from the bus.

### H. Ruled Out

| Candidate | Verdict | Evidence |
|:---|:---|:---|
| Worn or failing flash | ❌ Ruled out | 0 media errors, 100% spare, 3% used |
| Overheating | ❌ Ruled out | 0 minutes above the warning or critical temperature |
| Outdated firmware | ❌ Ruled out | Magician 9.0.2: `3B4QFXO7` is the latest for this drive |
| Filesystem corruption causing the panic | ❌ Unlikely | `EIO` hit every file, including `/boot` on a separate vfat partition |

---

## 4. Root Cause Conclusion

**Most likely cause (medium confidence):** the Samsung 980 fails to return from a deep APST power state (PS4) and drops off the PCIe bus. Garbage-collection stalls, caused by TRIM never running, probably made it worse. Once the drive is gone, `/` returns `EIO` for everything. systemd cannot start any helper process, the shutdown cannot unmount anything, and PID 1 dies, which panics the kernel.

**Not confirmed by logs:** every kernel message from the moment of failure was lost with the disk. §5.3 makes sure the next failure, if any, is captured.

---

## 5. Remediations Applied

### 1. Reclaimed Free Space and Enabled Weekly TRIM

```bash
sudo fstrim -v /
# /: 372.6 GiB (400074276864 bytes) trimmed

sudo systemctl enable --now fstrim.timer
# Created symlink '/etc/systemd/system/timers.target.wants/fstrim.timer' → '/usr/lib/systemd/system/fstrim.timer'.
```

The first scheduled run was Mon 2026-11-23 00:10.

### 2. Disabled NVMe APST

**Before** (`/boot/loader/entries/arch.conf`):
```
options		root=UUID=... rw pci=realloc
```

**After**:
```
options		root=UUID=... rw pci=realloc nvme_core.default_ps_max_latency_us=0 efi_pstore.pstore_disable=0
```

- `default_ps_max_latency_us=0` turns APST off completely, so the drive never enters the non-operational states PS3 and PS4.
- The cost is a little extra idle power, which does not matter on a desktop.
- If some power saving is wanted later, `5500` would allow PS3 (1,410 µs) and still block PS4 (10,000 µs).

Verify after boot:
```bash
cat /sys/module/nvme_core/parameters/default_ps_max_latency_us   # → 0
```

> ⚠️ `/boot/loader/entries/arch-fallback.conf` was **not** changed. Its options are still `root=UUID=... rw`. Booting the fallback entry runs with APST on and without panic-log capture.

### 3. Turned On Panic-Log Capture (`efi_pstore`)

- The Arch kernel is built with `CONFIG_EFI_VARS_PSTORE_DEFAULT_DISABLE=y`. `efi_pstore.pstore_disable=0` turns it on.
- On a panic, the kernel writes the end of its log (default `CONFIG_PSTORE_DEFAULT_KMSG_BYTES=10240`) into EFI variables. That storage survives the crash, unlike the dead disk.
- On the next boot, `systemd-pstore` moves it to `/var/lib/systemd/pstore/`.
- That saved log should include the NVMe timeout or reset messages and the panic reason.

```bash
cat /sys/module/efi_pstore/parameters/pstore_disable   # → N (capture on)
```

### 4. Tried `pcie_aspm=off`, Then Reverted It

`pcie_aspm=off` was added alongside the APST change, then removed after its effect showed up in the boot log.

- **It gave no benefit.** The BIOS's ACPI FADT table already tells Linux not to manage ASPM. This line appears in every boot, before and after the change:
  ```text
  ACPI FADT declares the system doesn't support PCIe ASPM, so disable it
  ```
  So Linux was already leaving the ASPM link settings to the BIOS. `pcie_aspm=off` does not switch ASPM off on a link; it only stops the kernel from changing it.
- **It had a real cost.** With ASPM support turned off, the kernel stops asking the firmware for control of the PCIe root ports:
  ```text
  # with pcie_aspm=off
  acpi PNP0A08:00: _OSC: not requesting OS control; OS requires [ExtendedConfig ASPM ClockPM MSI]
  # without it
  acpi PNP0A08:00: _OSC: OS now controls [PCIeHotplug SHPCHotplug PME AER PCIeCapability LTR DPC]
  ```
  Without that control, PCIe Advanced Error Reporting (AER) no longer reaches the kernel log. AER is the main evidence if the drive drops again.

Reverted with:
```bash
sudo sed -i 's/ pcie_aspm=off//' /boot/loader/entries/arch.conf
```

To really turn ASPM off on the drive's link, use the BIOS's PCH/PCIe ASPM setting, not the kernel parameter.

### 5. Firmware Check

Samsung Magician 9.0.2 (Windows) reported: *"Latest 3B4QFXO7 — You are currently running the latest version of Firmware."* There is no update to apply.

```text
$ sudo nvme fw-log /dev/nvme1
afi  : 0x1
frs1 : 0x374f584651344233 (3B4QFXO7)
```

Slot 1 is active, no new firmware is waiting to activate, and slots 2 and 3 are empty.

---

## 6. Verification & Follow-Up

### Check the drop rate (on or after 2026-11-26)

The old rate was about one abrupt ending every 2–3 days in mid-November. This prints the last timestamp of every boot that ended without a clean shutdown:

```bash
n=$(journalctl --list-boots --no-pager | tail -n +2 | wc -l)
for i in $(seq $((n-1)) -1 1); do
  c=$(journalctl -b -$i --no-pager -o short -n 300 2>/dev/null \
      | grep -cE 'Journal stopped|Reached target System Shutdown|Reached target.*Power-Off|Reached target.*Reboot|systemd-journald.*Received SIGTERM')
  [ "$c" = 0 ] && journalctl -b -$i --no-pager -o short-iso -n 1 | cut -c1-19
done
```

Any entry after `2026-11-19T17:57` means the fix did not hold, unless it matches a known power cut.

### If the drive drops again

1. **On the panic screen:** scan the QR code with a phone camera. It opens `panic.archlinux.org` with the full kernel trace.
2. **After rebooting:** check `/var/lib/systemd/pstore/` for the saved kernel log.
3. **In the journal:** search the boot before the crash for anything the kernel managed to write:
   ```bash
   journalctl -b -1 -k | grep -iE 'nvme|AER|pcieport|I/O error|EXT4-fs error'
   ```
4. **Escalation, in order:**
   - Reseat the drive.
   - Turn off PCH ASPM in the BIOS.
   - Move the drive to a CPU-attached M.2 slot.
   - Move the root filesystem to another drive.

---

## 7. Lessons Learned

1. **A disk that vanishes erases its own evidence.** If the journal lives on the failing disk, nothing about the failure gets saved. Panic capture (`efi_pstore`, or `netconsole` to another machine) has to be set up *before* the next crash.
2. **Enable `fstrim.timer` on every fresh Arch install.** It is off by default. Without it, an SSD slowly behaves as if it were full, and DRAM-less drives suffer the most.
3. **`pcie_aspm=off` does not mean "ASPM off".** It means "the kernel won't touch ASPM". On this board it also stops the kernel from taking control of the PCIe ports, which disables AER reporting. Change ASPM in the BIOS instead.
4. **NVMe device numbers are not stable.** `nvme0` and `nvme1` swap between boots here. Use the model name or `/dev/disk/by-id/` in commands and scripts.
5. **Clean SMART does not mean healthy behavior.** SMART only reports what the drive itself sees. A drive that falls off the bus logs nothing, so link and power-state problems never show up in SMART.
