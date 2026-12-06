# PDP-6/PDP-10 simulator errata

Audit date: 2026-08-24

Provenance notes updated: 2026-10-02

Base tree: `d61c7bce76c3374e253ff7953c613e8b7137af89`

This document records the PDP-6 simulator discrepancies that were found while
bringing up DAIMOS.  The fixes belong in the simulator: guest software should
not carry compatibility code for incorrect device semantics.

## Type 166 rounded floating ADD/SUB long results (v63)

File: `PDP10/kx10_cpu.c`.

The physical Type 166 rounded ADD/SUB implementation already produced MQ
in its hardware register layout. The generic floating exit path shifted
that result left again, dropping its most significant fraction bit.
Bypass generic MQ packing along with exponent packing. The physical
NRT2 shifts also used FMASK, allowing a displaced fraction bit to overwrite
the redundant sign bit. Use CMASK and insert AR0 explicitly as in the
documented AR_SH_LT/MQ_SH_LT paths. Finally, the FAT alignment path must
discard the smaller operand when the exponent gap exceeds 63; otherwise
its sign-extension residue survives in MQ.

The new pdp10-testkit `test-pdp6-long-fp-v61.py --rounded-sweep` checks
88 rounded long ADD/SUB cases (11 gaps, all four sign combinations,
two instructions) on identical AAP and SIMH DXRs. The independent signed
fixed-point reference predicts both physical words and the flags. The
installed baseline agreed in only 32 cases; the corrected private v63
build passes 88/88 paired executions and 264/264 oracle assertions per
backend. Eight initial vectors per opcode, two AC+1 seeds, confirm
FADRL/FSBRL 16/16 each. Scalar result words in the rounded sweep were
already identical; no new CPU-wide regression is claimed. The build's
register sanity checks pass. Production SIMH is not replaced.

The first MQ-packing-only experiment was rejected because it exposed the
incorrect physical shift mask. The second corrected the mask but left
12 large-gap discrepancies. The final v63 candidate fixes these without
guest or compiler workarounds. The separate long divide discrepancies
(12/128 initial paired cases) are corrected by v64 below.
See pdp10-gcc/TODO.md, Task F1 progress, for exact evidence locations.

## Type 166 floating division, all eight forms (v64)

File: `PDP10/kx10_cpu.c`.

The two old PDP6 floating division paths implemented inconsistent
negative normalization, rounding, remainder and divide-failure behavior.
All eight forms now share a single Type 166 FDT/DST/EMNF arithmetic path.
Compute the exact finite quotient and signed remainder, normalize the
physical AR/MQ pair and perform the documented single rounding return.
Divide failure preserves the destination and raises overflow. AC+1 is
output only for the long forms. The separate later-CPU implementation
and instruction-specific store dispatch are retained.

The pdp10-testkit `test-pdp6-fdv-v64.py` independently computes the
quotient/remainder and models the normalization in a signed fixed-point
integer. The original v63 SIMH failed 136 of 1232 operand/form cases;
v64 and AAP both pass 1232/1232. The additional `--address-sweep` passes
640/640 per emulator (five EA classes, two AC+1 seeds). All 7488
physical result/flag checks per backend pass; linked images agree.
The v61 initial long-result and rounded ADD/SUB matrices pass 128/128
and 88/88 paired cases; the integer IDIV v49 fixture passes 150/150.
KA10, KI10, KL10 and KS10 preprocessed source comparisons are identical
after normalizing the source filename. Register sanity checks pass.
No new full CPU regression or exhaustive raw-operand claim.

Private candidate: HOME/tmp/pdp6-simh-fdv-v64.xGbn9GJ9/pdp6-v64.
Production unchanged. F1b closed within the tested domain; F1c remains
open for broader representation research. See pdp10-gcc/TODO.md v64.

## Type 166 common normalization and supporting shifts (v65-v67)

File: `PDP10/kx10_cpu.c`.

The v63 rounded ADD/SUB path, generic unrounded path and v64 divide
normalizer were still distinct. All PDP6 ADD/SUB/MUL/DIV forms now use
one physical EMNF normalization routine. Preserve FMT residual E
sign-extension bits, FAT large-gap discard, FDT signed remainder,
NRT0.1 low-only zero test, FP HALF stop and single rounding return.
The original generic post-processing is bypassed for these forms.
Independent signed fixed-point oracles: 6192 FAM cases pass on AAP
and v65 (134 failures on v64); 1920 address/seed and 1232 FDV cases
pass on v66. See pdp10-testkit test-pdp6-fam-v65.py and the v64 FDV
fixture. No host floating arithmetic or guest workaround.

FSC must retain a scaled exponent-only zero word. ASH/ASHC/LSH/LSHC
previously decoded -256 as zero. ASH and ASHC must compare all lost
bits with the original sign, avoid oversized host shifts, and flag
negative left shifts beyond the complete payload width. v66 corrected
98 of 105 supporting failures; v67 fixes the seven remaining negative
all-one overshift flag cases. The independent support oracle passes
768/768 on AAP and v67; the original long matrix and FDV address
sweep also pass 128/128 and 640/640. Final register sanity checks pass.
KA10/KI10/KL10/KS10 preprocessed source identical to original 264563e
(after normalizing the source filename). This is source isolation,
not a fresh later-CPU runtime sweep. No physical hardware test.

Private v67: HOME/tmp/pdp6-simh-fp-v67.XGDMKoEs/pdp6-v67.
Production unchanged. Detailed characterization and arithmetic
feasibility: pdp10-doc/TOOLCHAIN/GCC-PDP6-NATIVE-DF-REPRESENTATION-20261204-V70.MD.

## Type 551 DECtape / Type 136: first block-number search (v1524)

File: `PDP10/pdp6_dtc.c`.

On a newly selected, stopped Type 551 transport, the model sets its
controller request to `DTB_REQ`. The first forward block-number
mark (RBN 0) was delivered while that request was still pending.
The `FNC_SRCH` handler forwarded block marks to the already-armed
Type 136 only when `DTB_ACT` was set, so the first mark was
silently skipped. The second and later marks worked.

This made a physical write/read of reserved block zero fail
on the PDP-6 even with a fully attached, otherwise functional
DECtape, while ordinary blocks 1, 0144, and 0200 worked.
DAIMOS v1520 relies on its existing reserved block zero for
the native DTFS `DTVOL1` identity. This is a controller
model error, not evidence that the filesystem must relocate
its identity or work around a broken search.

The simulator now changes a pending `FNC_SRCH` request from
`DTB_REQ` to `DTB_ACT` **before delivering the first forward
RBN mark**. The Type 136 transfer and actual DAIMOS tape
driver remain unchanged.

DAIMOS testkit `daimos-dtc-first-mark-v1524.sh` runs
real PDP-6 Type-551/Type-136 physical DTC3 one-block
write/read at RBN 0, 1, and 0144, using independent
host-generated native DTFS images. All three PASS on the
corrected simulator. The old installed v1470 simulator
reproducibly FAILS RBN 0 at its actual native assertion,
and previously passed RBN 1 and 0144. Existing native
stream/reverse/select-status/watchdog and the v1522/v1523
KCORE source-linked regressions PASS unchanged.

Full booted guest secondary DTFS mount and open-FILE recovery
requires separate acceptance; a passing physical block-zero
driver test is not that acceptance.

## Type 630 DCS

File: `PDP10/pdp6_dcs.c`

### PDP-6 line numbering

The PDP-6 Type 630 interface exposes scanner and send-buffer line numbers
without an offset.  The simulator had a `+2` result bias in `CONI DCSB` and a
matching `-2` bias in `CONO DCSB`.

The bias was introduced by SIMH commit `6c25bc60` as part of WAITS support.
The original Type 630 implementation in commit `930fc24f` did not contain the
bias.  The fix therefore applies direct line numbering to the PDP-6 build while
retaining the `+2/-2` convention for the KA10/WAITS build.

### DCSA/DCSB transmit selection

The PDP-6 Handbook describes the Type 630 transmit operations as follows:

- `CONO DCSB,E` loads the send-buffer line selection.
- `DATAO DCSA,E` sends through that send-buffer-selected line.
- `CONI DCSB,E` reads the receiver/scanner counter.
- `DATAO DCSB,E` sends through the receiver/scanner-selected line and releases
  the receiver scanner.

The simulator instead routed `DATAO DCSB` through the send buffer and routed
`DATAO DCSA` through the transmit scanner.  This can appear correct when only
line zero is tested because the initial scanner and send-buffer selections both
start at zero.

For the PDP-6 build the corrected implementation now:

- routes `DATAO DCSA` through `dcs_send_line`;
- routes `DATAO DCSB` through `dcs_rx_scan`;
- clears the selected receiver-ready flag after the transmit;
- releases the receiver scanner after `DATAO DCSB`;
- makes `CONI DCSB` return the receiver/scanner counter directly.

The KA10/WAITS path retains its historical SIMH behavior so the PDP-6 fix does
not regress WAITS compatibility.

## Type 516 magnetic tape, 7-track mode

File: `PDP10/pdp6_mtc.c`

### READ and READ BACKWARD parity verification

Seven-track tape characters contain six data bits and one parity bit.  The
simulator computed the expected parity bit correctly but compared it with zero
instead of comparing it with the parity bit actually stored in the tape byte.
This caused valid legacy seven-track images to assert `PARITY_ERR` for ordinary
characters whose expected parity bit was one, while failing to detect the
opposite mismatch.

The READ and READ BACKWARD paths now compare the computed parity bit with
`ch & 0x40`, matching the already-correct COMPARE parity check.

### WRITE and COMPARE six-bit word position

A 36-bit PDP-6 word contains six six-bit characters at bit positions 30, 24,
18, 12, 6, and 0.  READ and READ BACKWARD already used:

```
6 * (5 - i)
```

WRITE and COMPARE incorrectly used:

```
6 * (6 - i)
```

which starts at bit 36 and shifts every six-bit character one position too far.
WRITE and COMPARE now use the same `6 * (5 - i)` mapping as READ.

## SLAVE device mapping

File: `PDP10/pdp6_slave.c`

This commit supplies the SLAVE device with its `DIB` through `DEVICE.context`,
so PDP-6 device 0020 can actually be mapped when SLAVE is enabled.

## Type 167 I/O processor and Type 236 drum

File: `PDP10/pdp6_drum.c`

The Type 167/Type 236 implementation was reconstructed primarily from the
observable programming interface used by the PDP-6 JOSS-II sources rather
than from a complete hardware maintenance description. The source itself
records this provenance: the implemented programming interface follows the
JOSS-II sources, including their interpretation of the drum address as
16-word groups with unit selection in the upper address bits.

This is therefore a software-derived model of the hardware interface. It is
sufficient for the JOSS-derived behavior used during DAIMOS bring-up, but
details that are not visible to JOSS -- exact status-bit semantics, error
conditions, timing, rotational behavior, and other electrical/controller
details -- may be incomplete or inaccurate. The implementation should not be
treated as a verified reproduction of the Type 167 or Type 236 hardware
without comparison against original hardware documentation.

## Phil Petit calendar clock

File: `PDP10/ka10_pclk.c`

Stanford documentation establishes that Phil Petit's electronic calendar clock
was already attached to the Stanford system in March 1967, while that system
was still based on the PDP-6. SAILON-9, P. Petit, "Electronic Clock" (March
1967), describes an electronic clock providing microseconds, seconds, minutes,
hours, day, month, and year. The Stanford PDP-6 had entered service in June
1966; the KA10 PDP-10 was not installed until September 1968.

References:

- Stanford Artificial Intelligence Project, operating-note index, SAILON-9:
  https://ftpmirror.your.org/pub/misc/bitsavers/pdf/stanford/Stanford_CS_TR_Collection_2025-12-12/OCR/CS-TR-71-209-ocr.pdf
- SailDart SAIL history/timeline:
  https://www.saildart.org/simple/index-book-simple.html

The simulator did not implement the PDP-6 clock independently from original
PDP-6 schematics. This fork enabled and adapted the pre-existing SIMS
`ka10_pclk.c` Petit-clock model, originally written for the KA10/PDP-10
simulator. The historical record supports use of the Petit clock on the
PDP-6, but this audit has not established that the later KA10 interface and
the original PDP-6 installation were electrically or behaviorally identical.
The PDP-6 mode should therefore be regarded as historically motivated but not
hardware-verified.

## PDP-6 line printer

File: `PDP10/kx10_lp.c`

At the fork point the existing `kx10_lp.c` line-printer implementation was
already linked into the PDP-6 simulator and `lpt_dev` was already present in
the PDP-6 device table, but `NUM_DEVS_LP` explicitly disabled the device for
PDP-6 builds. Commit `31fcb5f` changed that configuration so the existing
line-printer device is instantiated for PDP-6.

No PDP-6-specific line-printer behavior was added or corrected as part of that
change. The device was enabled for practical use; its fidelity to the actual
PDP-6-connected line-printer hardware has not been established by this fork.
