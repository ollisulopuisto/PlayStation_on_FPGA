# Changelog

Changes of this fork, newest first. Upstream is pgate1/PlayStation_on_FPGA.

## [v26.12.25.2] - 2026-12-25

- The console's timers run in real time. They stood still whenever the CPU
  waited for memory, so a game could see only 143 of 263 screen lines pass per
  picture: waiting for a later line never ended, and music played from a timer
  was slow. A candidate for the Gran Turismo stop, not confirmed.
- The controller answers in real time too, so games that measure its answer
  with a timer still find it.
- The disc's second answers no longer get lost. When a game asked for the
  drive's status while the drive was still seeking, pausing or stopping, the
  answer "done" never came, and a game that waits for it waited for ever. Also
  a candidate for the Gran Turismo stop, not confirmed.
- European games run at 50 Hz. The picture always had 60 Hz, so they ran 20 %
  too fast. The lowest 16 of their 256 lines are still not shown.
- Timers interrupt when they pass their target, also when they count on instead
  of starting again there. Before, the interrupt came only at the overflow:
  too late, or 65,536 counts later than asked for.
- DMA interrupts follow the console's rules: none while the master switch is
  off, one when a finished channel's flag appears, and the summary bit that
  handlers read is right.
- An interrupt can no longer be lost when the CPU clears another one in the
  same clock.
- DMA starts by the start bits, not only for a few exact control values.
- The video decoder reports itself empty after a reset, as the console does.
  It still decodes nothing.
- New build option gte-shared: a 3D unit with one shared set of multipliers
  that gives the console's result in all 1,100 recorded cases (496 before).
  Its size on the chip is an estimate until a build has run: 700-1,200 ALMs
  and about 4 multiplier blocks instead of 5,078 and 47. The usual commands of
  a triangle take the same time as before, coloured light up to 13 clocks more;
  all are within one clock of the console's time or faster.
- New bench gte: the CPU and the 3D unit together from the instruction cache,
  with timer interrupts.
- About 1,600 logic blocks are free again: sound chip memories and I/O
  registers in block RAM, one drawing unit for polygons and rectangles. Same
  picture, sound and speed in simulation.
- Not tried on a Pocket yet.

## [v26.12.25.1] - 2026-12-25

- Two commands of the 3D unit that games use for coloured light and fog, CDP
  and DCPL, no longer stop the core for good. Upstream left them out.
- Distant scenery is sorted correctly: the average depth of a triangle became
  0 when its corners were further away than about 10,900.
- An instruction the CPU does not know raises the console's exception, and an
  unknown 3D command does nothing. Both used to stop the core.
- Pocket/gte compares the 3D unit with results recorded on a console.
- Games keep running while the disc loads. The CPU used to stand still until a
  whole sector had come from the SD card. In simulation the disc test takes
  20 % fewer clocks, and with a slow card (2 ms per block) a streaming test
  that did not finish in 6 million clocks takes 1.9 million.
- The disc is read at the console's speed, by the clock on the wall. It slowed
  down with the CPU before.
- CD audio tracks play, with volume, position reports, and stop at the end of a
  track. In simulation the sound equals the disc's, sample for sample.
  The Pocket loads one file, so a game with audio tracks (CUE and BIN files)
  must be converted once: `python3 tools/pocket/ps1_cue.py GAME.cue OUT.bin`.
  Games with one track need nothing.
- The disc answers how many tracks it has and where they start.
- Pausing the disc no longer raises a sound interrupt that nobody asked for.
- Builds with hold or pulse-width violations are no longer packaged. Pull
  requests run lint and all regressions; build actions are pinned.
- All 8 seeds fit (18,205-18,271 of 18,480 ALMs) and meet timing; the packaged
  one has +1.59 ns setup and +0.06 ns hold.
- Not tried on a Pocket yet.

## [v26.12.24.4] - 2026-12-24

- Voices and sound uploads no longer go wrong when the memory is busy. The
  sound chip repeated a waiting request with address 0, and the upload dropped
  halfwords. Both bugs came with putting sound memory into the shared SDRAM and
  are in all earlier builds of this fork that do so. The `textured` bench had
  a faulty upload's checksum as its expected value; it now has the right one.
- The sound chip writes its capture buffers: disc sound left and right, voices
  1 and 3. Games use them for lip movement, level meters and echo.
- Games can read sound memory by DMA. The transfer used to end without data.
- All 16 seeds (normal and diagnostic) fit and meet timing; the packaged ones
  have +2.12 and +1.65 ns setup, +0.12 and +0.07 ns hold.
- Not tried on a Pocket yet.

## [v26.12.24.3] - 2026-12-24

- Streamed disc audio with 8-bit samples plays; it was silent. In simulation
  mono and stereo equal the reference decoder's output, sample for sample.
- Not tried on a Pocket yet.

## [v26.12.24.2] - 2026-12-24

- Streamed disc audio (XA) plays: music, speech and effects that games stream
  from the disc. Volume, mute and the file/channel filter work. In simulation
  the sound equals a reference decoder's, sample for sample.
- While XA is on, the disc runs at the console's speed. Audio sectors no longer
  reach the game as data when the filter is on.
- The sound chip raises its interrupt: for voices, transfers and the capture
  buffer's position. A game that waited for it stopped.
- It fits: the first version needed 3-10 logic blocks more than the chip has.
  Two sound register copies moved to block RAM, and disc logic without effect
  is gone. All 16 seeds (normal and diagnostic) fit and meet timing; the
  packaged ones have +1.85 and +1.92 ns setup, +0.03 and +0.06 ns hold.
- Not done: 8-bit XA (silent), capture buffer contents, CD audio tracks.
- Not tried on a Pocket yet, and no commercial game was run.

## [v26.12.24.1] - 2026-12-24

- The disc drive reports its position (GetlocP); it always answered zero.
- A drawing list that waits for the CPU to add its end no longer stops the
  machine.
- The build fits reliably again. The chip is 98 % full and most seeds failed
  routing; with the new fitter profile `area-route-std`, now the default, all
  eight seeds fit and meet timing (best +2.4 ns).
- The build makes a package when at least one seed is good. One failed seed
  used to skip it.
- Not tried on a Pocket yet, and no commercial game was run.

## [v26.12.23.3] - 2026-12-23

- Faster: the CPU keeps running while the GPU draws (`cpu-during-draw`, on in
  the build). Same picture, memory and sound data in simulation, in 36 % fewer
  clocks for plain polygons and 19 % fewer with textures and sound transfers.
  Disc data also arrives sooner, because the drive no longer waits for the GPU.
- Games keep time: a vertical blank that began while the GPU was drawing was
  lost (1 of 4 arrived in the test). All arrive now.
- Things that froze the whole machine no longer do: unknown I/O addresses, GPU
  control commands and disc commands, long polylines, an interrupt or system
  call inside another one, waiting for a timer's "reached" flag, and reading
  sound memory by DMA (it ends, but the data is not transferred yet).
- GPU picture transfers are recognised under all their command codes.
- The disc loader hands words over through a FIFO (`sram-loader-fifo`, on in
  the build).
- New test programs for the simulator, `Pocket/sim/bench/`. They need no BIOS.
- Not tried on a Pocket yet, and no commercial game was run.

## [v26.12.23.2] - 2026-12-23

- The Pocket build reads the timing report of the Quartus version it uses. It
  called every result unknown and never made a package.
- The build tries all eight seeds by default.

## [v26.12.23.1] - 2026-12-23

- Merged upstream up to c2b8138: the ordering-table clear writes four words per
  memory command instead of two (43 % fewer commands over lengths 1 to 40), and
  the new SDRAM controller name.
- Discs are identified again: upstream's current source queues the drive's
  second GetID response but no longer answers it, which halts the disc
  controller at boot (code 0x38). The answer is restored as source fix F11.
- The build options (data cache, palette cache, 40 MHz, no reverb and so on)
  apply to the current sources again. The previous upstream merge had left all
  of them unusable, and a test now checks every one.
- The CPU data cache drops every word an ordering-table burst writes, also over
  a cache-line boundary. Keeping the old one-word rule would have shown the
  CPU stale lists.
- The Pocket build workflow uses the recipe that fits the device and closes
  timing, with the CPU data cache and the palette cache on. Its old default
  could not fit. Seeds and flags stay adjustable per run.
- Not tried on a Pocket yet.
