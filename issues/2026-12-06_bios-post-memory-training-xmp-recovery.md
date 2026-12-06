# Hardware Incident & Recovery Report: BIOS POST Failure, Memory Training Fallback & XMP Recovery

**Date**: 2026-12-06  
**System**: Gigabyte B660M AORUS ELITE DDR4 (BIOS `F22`, `03/09/2023`) / Intel Core i5-13500 (20 threads)  
**OS**: Arch Linux (Kernel `7.3.6-arch1-2` / `systemd-boot 258.1-1-arch` / UEFI `2.80`)  
**Devices Involved**:  
- **Memory**: Patriot Memory `3600 C18 Series` `16 GiB` DDR4 UDIMM (SK Hynix DRAM, `2021-W52`, Serial `0x122100B4`, EEPROM `/sys/bus/i2c/drivers/ee1004/16-0051`) installed in `Controller0-ChannelA-DIMM1` (`1/4` slots populated, single-channel)
- **Boot / Firmware**: UEFI `2.80` (`American Megatrends 5.27`), `systemd-boot 258.1-1-arch` (`Boot0003* UEFI OS` on `/boot`, PARTUUID `5f1324ae-e58a-47b4-9a78-f0510e7aafdd`), `rtc_cmos` (`rtc0`)

**Status**: ⏳ Stabilized at `3200 MT/s` (`1.35 V`) & Boot Order Restored — Privileged Stress Test & Cold-Boot CR2032 Check Pending

---

## 1. Executive Summary & Reported Symptoms

The motherboard failed POST—almost certainly during memory training—and presented the Gigabyte boot failure recovery screen after dropping the Patriot Viper Steel DDR4-3600 module down to safe JEDEC fallback defaults (`2128.12 MHz` / `DDR4-2133`).

Key findings from Arch Linux verification after BIOS recovery:
- **Memory is off the `2133 MT/s` fallback:** `dmidecode` confirms `Configured Memory Speed: 3200 MT/s` at `Configured Voltage: 1.35 V` (XMP DRAM voltage applied, multiplier/speed currently at `3200 MT/s` rather than `3600 MT/s`).
- **UEFI boot order and Secure Boot are intact:** `systemd-boot` (`Boot0003* UEFI OS`) is #1 in `BootOrder` (`0003,0000,0004`), ahead of both `Windows Boot Manager` entries, and `Secure Boot` is `disabled`.
- **Single-channel configuration confirmed:** Both `journalctl -b -k` (`DMI: Memory slots populated: 1/4`) and `dmidecode` report `1× 16 GiB` DIMM installed (`Controller0-ChannelA-DIMM1`), matching the physical single-stick setup.
- **CPU power limits & cooling verified:** Motherboard `Auto` leaves Intel RAPL PL1/PL2 uncapped (`4095.0 W`), sustaining full all-core boost (`4091–4095 MHz` average across 20 threads, `112–119 W`, `69 °C` peak) over a 60 s `stress-ng` run and idling at `4.57–5.77 W` (`798–799 MHz`, `28–30 °C`).
- **No hardware/MCE errors logged:** The current boot kernel log shows `RAS: Correctable Errors collector initialized` with no MCE, EDAC, or memory hardware errors, and `rtc0` kept accurate UTC time (`2026-12-06 08:31:34`).
- **Full DRAM stress test and cold-boot CR2032 test are still pending** (unprivileged `memtester` hit `ulimit -l` = `8192` KiB and only locked `8 MB`).

---

## 2. Why `Enter BIOS` Was Chosen & Recovery Strategy

1. **Avoid *Load optimized defaults*:** On Gigabyte boards, loading optimized defaults typically resets UEFI boot priority (placing `Windows Boot Manager` ahead of Arch) and re-enables `Secure Boot`, blocking `systemd-boot` unless custom keys (e.g., `sbctl`) are enrolled.
2. **Boot settings verified in BIOS:**
   - `CSM Support`: `Disabled`
   - `Secure Boot`: `Disabled`
   - `Boot Option #1`: Arch / `systemd-boot` (`UEFI OS`)
3. **Memory / IMC considerations for i5-13500 on B660:**
   - Non-K 13th Gen CPUs (`i5-13500`) have a locked System Agent voltage (`VCCSA` ~`0.90–0.95 V`), which can make `DDR4-3600` borderline in `Gear 1` on B660 boards—especially on cold boots.
   - Stabilizing options: enable `X.M.P. Profile1` (`1.35 V`), set `Memory Boot Mode` to `Disable Fast Boot` (clean training on cold start), and either run `32.00` (`3200 MT/s`) / `34.00` (`3400 MT/s`) in `Gear 1` or switch `Memory Gear Mode` to `Gear2` for `3600 MT/s`.
   - If resets occur specifically after removing wall power or flipping the PSU switch off, the CR2032 CMOS battery is depleted.

---

## 3. Arch Linux Verification Evidence (Current State)

### A. Memory Configuration (`sudo dmidecode -t memory` & `decode-dimms`)

`dmidecode` confirms active DRAM settings (`3200 MT/s` @ `1.35 V` on a `3600 MT/s`-rated stick):

```text
	Size: 16 GiB
	Locator: Controller0-ChannelA-DIMM1
	Bank Locator: BANK 0
	Type: DDR4
	Speed: 3600 MT/s
	Configured Memory Speed: 3200 MT/s
	Minimum Voltage: 1.2 V
	Maximum Voltage: 1.35 V
	Configured Voltage: 1.35 V
```

The remaining three slots (`Controller0-ChannelA-DIMM0`, `Controller1-ChannelA-DIMM0`, `Controller1-ChannelA-DIMM1`) report `Size: No Module Installed`.

`decode-dimms` (reads SPD EEPROM only, not live BIOS training):
- **Module Manufacturer:** `Patriot Memory`
- **DRAM Manufacturer:** `SK Hynix`
- **Part Number:** `3600 C18 Series` (`16384 MB`, 2 ranks, `15-15-15-36` @ `2133 MT/s` JEDEC base, `1.2 V`)

### B. UEFI Boot Order & Secure Boot (`efibootmgr` & `bootctl status`)

```text
BootCurrent: 0003
Timeout: 1 seconds
BootOrder: 0003,0000,0004
Boot0000* Windows Boot Manager	HD(1,GPT,d5309fcb-7512-4c0b-9d57-316dbf508fc8,0x800,0x32000)/\EFI\Microsoft\Boot\bootmgfw.efi...
Boot0003* UEFI OS	HD(1,GPT,5f1324ae-e58a-47b4-9a78-f0510e7aafdd,0x800,0x400000)/\EFI\BOOT\BOOTX64.EFI...
Boot0004* Windows Boot Manager	HD(1,GPT,5f1324ae-e58a-47b4-9a78-f0510e7aafdd,0x800,0x400000)/\EFI\Microsoft\Boot\bootmgfw.efi...
```

`bootctl status` confirms:
- `Secure Boot: disabled (unknown)`
- `Current Boot Loader`: `systemd-boot 258.1-1-arch` (`Loader: /boot//EFI/BOOT/BOOTX64.EFI`)
- `Current Entry`: `arch.conf` (`/boot//loader/entries/arch.conf`)
- Kernel cmdline: `initrd=\intel-ucode.img initrd=\initramfs-linux.img root=UUID=e8a2b95d-c83a-4f57-89dd-e03fde7054a1 rw pci=realloc nvme_core.default_ps_max_latency_us=0 efi_pstore.pstore_disable=0`

*(Note: `/boot//EFI/systemd/systemd-bootx64.efi` is present on the ESP without a separate `Linux Boot Manager` NVRAM entry; booting currently succeeds via `Boot0003* UEFI OS`. `sudo bootctl update` can register it if desired, though not required.)*

### C. Kernel Logs, Thermals & RTC (`journalctl -b -k`, `sensors`, `/sys/class/rtc/rtc0`)

- **Boot errors (`journalctl -b -p err..emerg`):** No MCE, EDAC, or memory errors (`RAS: Correctable Errors collector initialized` with 0 errors). Existing `sr0` optical/virtual read errors, `ddcutil` I2C monitor feature warnings, and udev `adbusers`/`plugdev` group warnings are unrelated.
- **RTC clock:** `rtc_cmos` registered as `rtc0` and initialized system clock from `2026-12-06T08:31:37 UTC` (`14:31:37 +06:00`).
- **Idle CPU/board temps (`sensors`):** `Package id 0: +28.0°C`, cores `25–27°C`, `gigabyte_wmi` sensors `28–34°C`.
- **Unprivileged `memtester 512M 1`:** Passed all subtests, **but** due to `ulimit -l` (`8192` KiB), `mlock` reduced the allocation down to `8MB (8388608 bytes)`—too small to validate DRAM beyond CPU cache.

### D. CPU Power Limits, Sustained Turbo & Idle Efficiency (`intel-rapl` & `turbostat`)

- **RAPL Power Limits (`/sys/class/powercap/intel-rapl:0/`):**
  - `long_term` (PL1): `4095.0 W`
  - `short_term` (PL2): `4095.0 W`
  - `constraint_0_time_window_us` (Tau): `8.0 s`
  - Gigabyte `Auto` leaves PL1/PL2 uncapped at the register maximum (`4095.0 W`), so no BIOS power-limit unlock is needed.
- **60 s All-Core Load (`stress-ng --cpu 0 -t 60s` + `turbostat --Summary --quiet --show Busy%,Bzy_MHz,PkgTmp,PkgWatt -i 2`):**
  - `Busy%` held `99.13–99.77%` across the full 60 s run (`94.17%` during ramp-down).
  - `Bzy_MHz` stayed locked at `4091–4095 MHz` (20-thread average) with no drop-off past the 8 s Tau window, confirming zero power or thermal throttling.
  - `PkgWatt` drew `112.16–119.13 W` under sustained load and returned to `6.94 W` (`3.20%` busy, `798 MHz`, `34 °C`) within seconds of stopping.
  - `PkgTmp` peaked at `69 °C` (~31 °C below the `100 °C` thermal limit).
- **Idle Scaling & Package C-States (`turbostat --Summary --quiet --show Busy%,Bzy_MHz,PkgTmp,Pkg%pc2,Pkg%pc6,Pkg%pc8,PkgWatt -i 2`):**
  - `scaling_governor`: `powersave`; `energy_performance_preference`: `power` (`power-profiles-daemon` currently in `power-saver`; switching to `balanced` via `powerprofilesctl set balanced` is optional for snappier desktop bursts on AC).
  - At idle (`1.59–2.88% Busy%`), clocks drop to `798–799 MHz` and `PkgWatt` settles at `4.57–5.77 W` (`28–30 °C`), bursting briefly to `4.2–4.68 GHz` (`25–44 W`) under interactive load.
  - `Pkg%pc2`, `Pkg%pc6`, and `Pkg%pc8` remain `0.00%`: core C-states are active (confirmed by the `~5 W` idle draw), while deeper Package C-states are blocked—expected while `nvme_core.default_ps_max_latency_us=0` is kept in the kernel cmdline to prevent NVMe SSD dropouts (intentional stability trade-off; do not remove).

---

## 4. Remaining Verification Steps

1. **Privileged Memory & IMC Stress Test**
   - With `memtester` (`4.7.1-1`, already installed):
     ```bash
     sudo memtester 4G 2
     ```
     *(Or close heavy apps and test `10G`–`12G`.)*
   - Or install `stressapptest` for stronger IMC / XMP / Gear-mode coverage:
     ```bash
     sudo pacman -S stressapptest
     stressapptest -W -s 300 -M 4096
     ```
   - Watch temperatures and kernel errors during/after the run:
     ```bash
     watch -n 2 sensors
     journalctl -b -k | grep -iE "mce|hardware error|edac"
     ```

2. **Warm Reboot & Cold-Boot / CR2032 Battery Test**
   - Warm reboot (`systemctl reboot`) and verify `Configured Memory Speed` remains `3200 MT/s`.
   - Full AC power loss test: `systemctl poweroff`, turn PSU switch off (or unplug wall power) for 2–5 minutes, power on, and verify:
     ```bash
     sudo dmidecode -t memory | grep -E "Configured Memory Speed:|Configured Voltage:"
     cat /sys/class/rtc/rtc0/date /sys/class/rtc/rtc0/time
     ```
   - If the RTC date/time resets: replace the motherboard CR2032 battery.
   - If the RTC holds but memory falls back to `2133 MT/s`: set `Memory Boot Mode = Disable Fast Boot` and keep `3200 MT/s` (`Gear 1`) or use `Gear2` if testing `3600 MT/s`.

3. **Hardware / Speed Checks (Optional)**
   - **Slot count:** Single-channel `1× 16 GiB` physical configuration confirmed (`Controller0-ChannelA-DIMM1`).
   - **Power profile (Optional):** `powerprofilesctl set balanced` if `power-saver` (`EPP=power`) feels sluggish on desktop bursts; leave `nvme_core.default_ps_max_latency_us=0` untouched.
   - **Target speed:** Current `3200 MT/s @ 1.35 V` is safe for Gear 1 on the i5-13500; only bump back to `3600 MT/s` if desired and re-run step 1 & 2.
