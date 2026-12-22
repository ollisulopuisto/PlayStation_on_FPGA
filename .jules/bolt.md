## 2026-12-15 - Catch stale Pocket build-prep source pins early

The merged #17 description recorded four stale inputs that blocked default
project preparation. The local test runs the production patcher on the two
committed Pocket top inputs and checks all seven copied-input pins without
Quartus or a template download. It flags the original core and three JTAG
mismatches on the pre-fix revision and passes on master. Tests only.

## 2026-12-13 - Let the lexer pattern account for every character
**Learning:** A catch-all alternative at the end of the token regex reports the first invalid character without checking the start/end position of every match. On the prepared PS1 core build path, elapsed translation was 228.0 ms before and 217.9 ms after (14/14 paired wins, byte-identical 1,108,879-byte Verilog). Four fixed seeds gave identical tokens or error messages in 4,000 additional lexer cases. No FPGA runtime claim.

## 2026-11-10 - Fast-path macro replacement with targeted regex in sflp_parse.preprocess
**Learning:** In SFL+ preprocessor passes (`sflp_parse.preprocess`), defining any macro in a file (via `#define` or `%d`) previously forced every subsequent line to execute `RE_WORD.sub(lambda mm: macros.get(mm.group(), mm.group()), line)`. This executed a generic word-splitting regex on thousands of lines and invoked a Python lambda on tens of thousands of irrelevant words (e.g. >23,000 words in `drawPoly.sflp`), even though >90% of lines contained no macro identifiers. Adding a fast-path substring check (`any(m in line for m in macros)`) and compiling a targeted word-boundary pattern matching only declared macro names (`\b(?:...)\b`) reduces preprocessing latency across macro-bearing files by ~57–63% (e.g. `drawPoly.sflp` 3.91ms -> 1.44ms, t=89.72; `R3000A.sflp` 6.04ms -> 2.61ms, t=195.93; `dsp_ch.sflp` 2.34ms -> 0.99ms, t=86.07; all p < 0.0001) while preserving exact macro substitution semantics.
**Action:** When performing macro expansion across lines of source files, use a quick substring membership check before evaluating regular expressions, and compile a targeted word pattern matching only the active macro keys instead of evaluating every word token in the language.

## 2026-11-10 - Eliminate dynamic regex compilation in Scope.instance_element
**Learning:** In compiler passes translating hardware description blocks containing instance arrays (e.g. `DigitalSignalProcessor.sflp`, `SoundProcessingUnit.sflp`), resolving instance element names (`name[value]` -> `name_XX`) was dynamically compiling regexes (`re.fullmatch(re.escape(base) + '_[0-9A-F]+', name)`) for every key in the lexical environment on every reference. Because `base` changes and is interpolated, Python's internal regex pattern cache was churned across ~27,000 matches. Replacing the regex match with string prefix testing (`name.startswith(prefix)`) and character validation against a frozenset of hex digits yields bit-for-bit identical results while speeding up translation of modules with instance arrays by ~34% (114.2ms -> 75.0ms, t=87.06, p < 0.0001).
**Action:** Avoid dynamic regex pattern creation/matching inside lexical environment searches and hot compiler passes; simple string prefix and frozenset membership tests are vastly faster and preserve exact semantics.

## 2026-11-07 - Eliminate generator expressions in hot AST recursive transformations
**Learning:** In compiler passes such as `Scope.expr()` in `sflc.py`, recursive AST transformations over expressions call traversal methods tens to hundreds of thousands of times. Constructing tuples with generator expressions like `tuple(self.expr(x, env) ... for x in n)` allocates a Python generator object and incurs generator protocol iteration overhead on every AST node. Replacing `tuple(...)` around a generator expression with `tuple([...])` using a list comprehension reduces frame creation overhead, and combining it with cached node tag `tag = n[0]` and `env.get()` in identifier resolution achieves a statistically robust ~7% translation speedup (p < 0.001) on non-trivial designs.
**Action:** In compiler passes with high recursion counts, avoid generator expressions for small collections; list comprehensions inside container constructors (`tuple([...])`) are significantly faster.

## 2026-11-07 - No further bounded measurable targets in repo
**Learning:** All algorithmic hot paths measurable via bounded local benchmark are now covered: sflc.py `guard()` memoization (PR #9 merged), sflc.py `conflict_checks` pre-render (PR #10 open), sflp_parse.py `preprocess`/`lexer` (PR #11 open). Every other Python file (pocket/, apf/, sflc/area/, sflc/tests/) is validation/manifest/remote-host/simulation code with only linear scans over tiny data — no O(n²) or otherwise measurable bottleneck. HDL files CAN be benchmarked locally with Icarus Verilog (verified via Pocket/tb/tb_psx_mem.sv + iverilog/vvp; PR #12 optimized psx_mem_fabric.sv `bounded_mask` loop, ~12% faster simulation, p<0.001). docs/POCKET_SFLC_AREA.md confirms compiler-side lowering is "at the floor this structure allows."
**Action:** Future runs should profile HDL testbenches under Icarus before reporting NO_TARGETS_LEFT; HDL combinational loops are measurable. Report NO_TARGETS_LEFT only if no measurable target remains across Python AND HDL tooling.

## 2026-11-06 - Dispatch Parser Statements by Token Kind Rather than Linear Keyword Matching
**Learning:** In recursive descent AST parsers like `sflp_parse.py`, linear keyword checks (`if self.at('kw1'): ... elif self.at('kw2'): ...`) in hot methods like `action()` waste significant CPU cycles repeatedly checking keywords even though token kind (`name` for identifiers vs `kw` for statements vs `op` for blocks) already partitions the grammar. Unpacking sets into variadic helper arguments (`*self.DECL_KW`) also allocates tuples on every call.
**Action:** Always dispatch statement parsers by token kind first, and use dedicated set membership helpers (`at_decl()`) instead of unpacking collections into `at(*set)`.

## 2026-11-07 - Rejected: byte-lane mask loop in psx_mem_word_adapter.sv
**Learning:** The same 16-iteration byte-lane loop pattern (fixed in `psx_mem_fabric.sv` via PR #12) exists in `psx_mem_word_adapter.sv`. Replacing it with bitmask ops (`req_mask & ((1 << (2*len)) - 1)` and `(1 << (2*len*8)) - 1`) is functionally equivalent but NOT measurable: `tb_psx_mem` simulation time is dominated by testbench scoreboard/traffic overhead, not the DUT's combinational mask computation. Interleaved paired runs (10 pairs, +cycles=5000): baseline avg 3.052s vs optimized avg 2.950s, but paired t-test t ≈ -0.5 (p > 0.5) — within run-to-run noise. Some paired runs showed optimized slower.
**Action:** Do not re-attempt combinational mask optimizations in RTL that is only a small fraction of testbench simulation time. Before investing in an HDL optimization, verify the target is a measurable fraction of simulation time with a quick baseline.

## 2026-11-07 - Rejected: lex() whitespace m.group() caching in sflp_parse.py
**Learning:** Skipping `m.group()` for whitespace tokens in `lex()` (using finditer + `continue` for 'ws' kind) is functionally equivalent but NOT measurable. `test_01_parse_original_sources` interleaved paired runs (10 pairs): baseline avg 9.471s vs optimized avg 9.423s, paired t-test t = -0.44 (p > 0.05) — within run-to-run noise. Whitespace tokens are a tiny fraction of total tokens and `m.group()` is cheap.
**Action:** The lexer hot spot (12.3s cumulative) is dominated by per-token Python object construction (`Tok(...)`), not `m.group()`. Do not re-attempt micro-optimizations that don't address the dominant cost.

## 2026-11-07 - Rejected: at() single-arg fast-path in sflp_parse.py Parser
**Learning:** `at()` has 13M calls / 1.1s tottime but optimizing it to bypass tuple packing and `cur.val in vals` for single args yields NO measurable gain: `test_01_parse_original_sources` interleaved paired runs (12 pairs): baseline avg 9.600s vs optimized avg 9.610s, paired t-test t = +0.08 (p > 0.05) — within run-to-run noise. `at()` is not on the critical path; the dominant costs are `circuit`/`circuit_item`/`action` recursion and per-token object construction.
**Action:** Do not re-attempt `at()` micro-optimization. The remaining parse cost is structural (recursive descent over 4599 files / 37MB), not fixable by a <50 line tweak.

## 2026-11-07 - Re-sweep: still no measurable targets
**Learning:** Full `run_tests.py` is ~1.9s, of which ~1.75s is iverilog/vvp subprocess wait; all sflc/sflp_parse Python together is ~0.2s, so there is nothing left to win there. Remaining RTL loops (fabric arbiter, sdram128 gather, spu_dsp_shared voice loop) are real logic, not avoidable work. `diagnostic_core.sv` and `ram_320x240x15_dp.sv` are trivial; their sim time is all testbench. On Ubuntu 22.04's Icarus 11, `tb_sdram128_*`, `tb_i2s_cdc` and the audio benches fail to parse because they need Icarus 13. `tb_spu_shared`/`tb_psx_boot` also need the generated `PlayStation_core.sv` from the proprietary SFL flow.
**Action:** Report NO_TARGETS_LEFT unless new code lands. Re-checking the SPU/SDRAM RTL first needs Icarus 13 and the generated core sources.

## 2026-12-16 - Bound Pocket diagnostic packaging memory

Stream the conversion of ordinary RBF files and the three large manifest
hashes. On a synthetic 16 MiB RBF, median peak RSS was 48,138 to 17,778 KiB
across six paired processes, with identical contents across all ZIP members.
The converter source and resulting archive digests still describe the actual
files. Existing hard-link aliases retain the prior read-before-write path.

## 2026-12-18 - Reuse SFL+ parses for recovered interfaces

Hierarchical code generation previously parsed exact-sibling sources once to
recover their interfaces and again to emit them. Reuse the parsed source only
within that hierarchical translation. The prepared PlayStation core dropped
from 67 to 34 parser calls and emitted the same Verilog bytes; its median
translator time fell from about 465 to 334 ms in paired local runs.

## 2026-12-19 - Reuse widths of SFL+ expression prefixes

Memoize width results only while emitting a long left-associated expression.
A 128-term fixture dropped from 8,255 to 255 leaf width checks. The prepared
PlayStation core emitted identical Verilog and translated at 333.4 to 324.9 ms
median over 12 alternating pairs. Short expressions do not allocate a cache.
