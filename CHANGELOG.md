# Changelog

Changes of this fork, newest first. Upstream is pgate1/PlayStation_on_FPGA.

## [v26.12.23.1] - 2026-12-23

- Merged upstream up to c2b8138: the ordering-table clear writes four words per
  memory command instead of two (43 % fewer commands over lengths 1 to 40), and
  the new SDRAM controller name.
- Discs are identified again: upstream's current source queues the drive's
  second GetID response but no longer answers it, which halts the disc
  controller at boot (code 0x38). The answer is restored as source fix F11.
- The Pocket build workflow uses the recipe that fits the device and closes
  timing, with the CPU data cache and the palette cache on. Its old default
  could not fit. Seeds and flags stay adjustable per run.
- Not tried on a Pocket yet.
