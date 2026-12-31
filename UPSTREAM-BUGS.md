# Bugs found in MIT/GNU Scheme 12.1 while porting to Apple Silicon

Found 2026-07-18 while bootstrapping a cross-build on macOS 27
(arm64, host = official 12.1 x86-64 binary dist under Rosetta 2,
Apple clang 21).  All four verified present in 12.1 and in upstream
master as of 50fe4bea2 (2026-09-22).  Bugs 1-3 were reported on the
Savannah tracker (bugs 69124, 69125, 69126), and upstream reports all
three fixed on 2026-12-24.  This port has its own fixes, not upstream's
commits.  Bug 4 overlaps upstream patches 10615 and 10607 (see below).

## 1. Heap out-of-bounds read/write from make-bytevector (memory safety)

`src/microcode/bytevector.c`, the `allocate-bytevector` primitive:
the size argument is read with the unbounded `arg_ulong_integer`.
R7RS `make-bytevector` passes its `k` straight through with no bound,
so a size near `2^64` reaches `allocate_bytevector`, where
`BYTES_TO_WORDS(nbytes + 1)` wraps to a one-word allocation while
`SET_BYTEVECTOR_LENGTH` still records a length of roughly `2^58`.
Every later `bytevector-u8-ref` / `-set!` / `-fill!` / `-copy!`
bounds-checks against that bogus length, giving an arbitrary heap
out-of-bounds read and write reachable from ordinary, safe Scheme.

Fix: bound the argument with `arg_ulong_index_integer(1, 1UL <<
DATUM_LENGTH)`, the idiom `vector.c` already uses for
`ALLOCATE-NM-VECTOR` and `%MAKE-RECORD`.  (Fixed in this port.)
Upstream reports it fixed in commit b25e053de42e (bug 69124,
2026-12-24), with other bugs of the same class fixed in separate
commits.

## 2. Use-after-free in fasdump corrupts every dumped primitive table

`src/microcode/fasdump.c` (`prim_dump`): `make_prim_renumber`
registers `free_prim_renumber` with `tat_always`, so
`transaction_commit ()  /* 2 */` frees `current_pr`.  The header
initialization then reads `(current_pr->next_code)` to set
`FASLHDR_N_PRIMITIVES`.  This benign-looking stale read returned the
right value for years; macOS 26+'s zero-on-free allocator makes it
read 0.  Result: every dumped FASL has a populated primitive-table
*body* but declares 0 entries, so on load `new_prim_table` is used
uninitialized and primitive references resolve to garbage.  First
visible symptom in a build: `syntax-runtime` dies on `srfi-1.scm`
with an unprintable `bad-range-argument` from
`primitive-procedure-arity` (the datum is a primitive with a corrupt
name read from an `.ext` file).

Fix: capture `next_code` before the commit.  (Fixed in this port.)
Upstream reports it fixed in commit 8aeda7fa4619 (bug 69125,
2026-12-24).

## 3. x86-64 compiler emits illegal ternary IMUL for checked left shifts >= 31

`src/compiler/machines/x86-64/rulfix.scm`, `load-fixnum-constant`'s
shift case: a left shift with overflow detection is open-coded as
IMUL by `2^n` (comment: "SHL fails to set the overflow flag for
n>1").  The ternary IMUL immediate is a signed 32-bit field, so it
can hold at most `2^31 - 1`; for `n >= 31` the multiplier `2^n`
exceeds that.  At `n = 31` the constant still fits an unsigned 32-bit
word, so `with-unsigned-immediate-operand` passes an out-of-range
immediate; at `n >= 32` it materializes the constant in a register,
producing `(IMUL Q r r r)`.  Either way the assembler rejects it,
e.g. `illegal instruction syntax (imul q (r 1) (r 1) (r 0))`.

Trigger: compiling `machines/aarch64/rules3.scm`
(`make-closure-padded-format` does `(shift-left word 32)`), i.e. any
x86-64-hosted cross-build of the aarch64 compiler.  The multiply
case a few lines up already handles the fallback correctly with
binary `(IMUL Q target temp)`; the shift case should do the same.

Fix: the shift case now calls `multiply-fixnum-constant`, which picks
the ternary or binary form.  (Fixed in this port, with a regression
test in `tests/compiler/test-checked-shift.scm`.  Before the fix that
test failed for every open-coded shift from 31 to 56.  Tested on x86-64
Linux.)  Upstream reports it fixed in commit bd1bdad59340 (bug 69126,
2026-12-24).

## 4. Tools band dump runs out of heap with a misleading error

`Makefile.tools`'s `tools/compiler.com` / `tools/syntaxer.com`
recipes invoke the host Scheme without `$(HOST_COMPILER_HEAP)` (and
configure leaves that variable empty for most hosts).  Loading the
full compiled compiler into `tools/runtime.com` to `disk-save`
exhausts the default heap partway through, and the failure surfaces
as: `Attempt to read binary file .../fgopt/delint.com failed: either
it's not binary or the wrong version` -- the file is fine and loads
standalone, which makes this look like fasl corruption rather than
allocation failure.  Suggested: pass `$(HOST_COMPILER_HEAP)` in
those recipes, default it non-empty, and make the fasload error
distinguish out-of-heap from bad-format.

Fix: configure now defaults `HOST_COMPILER_HEAP` to `--heap 200000`
if the host Scheme can start with that much (32-bit hosts can't), and
both recipes pass it.  Setting `HOST_COMPILER_HEAP` when running
configure overrides the default.  (Fixed in this port.)

Upstream overlap, checked 2026-12-27: Savannah patch 10615, applied as
a26dae744f6f on 2026-12-24, fixes a neighbouring problem.  The small
`--heap 10000` was chosen by target, which cut the heap on 64-bit hosts
building for 32-bit SVM; upstream now asks the host its word size.  The
check here goes by the host too.  Patch 10607 reworks
`Makefile.tools.in`, so expect a merge conflict there.  Neither
description mentions the band recipes or a larger 64-bit default.

The failure did not reproduce on x86-64 Linux (host = Ubuntu's 12.1
package, target = aarch64le).  There the dump succeeds with the default
heap and with `--heap 1000`; with `--heap 500` it stops with a clear
`;Aborting!: out of memory`.  `fasload.c` also has a separate error for
a file too big for the heap.  So the misleading message on macOS may
have another cause, and the fasload error is left unchanged.  The fix
has not been retested on macOS.
