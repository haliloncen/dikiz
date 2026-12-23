#!/bin/zsh
# The Swift tests, the same way on every Mac and on GitHub: built once, then every test target as a process of its own,
# several at a time. Inside a process one test after the other: nearly all of them need its main thread. A new folder
# Tests/<Name>Tests is found by itself, and so is a new suite. Adapted from Zembil (preview/scripts/test.sh).
#
# Usage: scripts/test.sh [options] [target ...]      (no target: all of them)
#   --budgets     only the time budgets, one after the other. They measure this machine, so they run on the owner's Mac
#                 before a release, with nothing else going on, and never on GitHub (docs/ci.md, "Which Swift tests run").
#                 The other runs leave them out.
#   --part N/M    the N-th of M parts of about the same length, for several machines
#   --no-build    run what was built last
#   --jobs N      processes at a time (default: one per CPU)
#   --slow        on the efficiency cores at background priority, about four times slower than GitHub's machine: shows what
#                 depends on timing; time limits fail there, any other failure is real
#   --list        print what would run, and how long it takes there, and stop
set -euo pipefail
cd "${0:A:h:h}/Packages/DikizKit"
budgets=0 build=1 slow=0 list=0 jobs=$(sysctl -n hw.ncpu) part=1 parts=1 targets=()
while (( $# )); do
  case $1 in
    --budgets) budgets=1; shift ;;
    --part) part=${2%/*} parts=${2#*/}; shift 2 ;;
    --no-build) build=0; shift ;;
    --jobs) jobs=$2; shift 2 ;;
    --slow) slow=1; shift ;;
    --list) list=1; shift ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "test.sh: unknown option $1" >&2; exit 2 ;;
    *) targets+=("$1"); shift ;;
  esac
done
if (( part < 1 || part > parts )); then echo "test.sh: there is no part $part of $parts" >&2; exit 2; fi

# The time budgets: every suite named *PerfTests or *PerformanceTests, and three tests in other suites. The guards
# against runaway input (…IsFast, …Quickly, the bombs) have limits of seconds and run everywhere.
budget='^([A-Za-z0-9]+\.[A-Za-z0-9]*(Perf|Performance)Tests/|SecretSniffTests\.TextMaskingTests/testEndlessLines|HighlightTests\.HighlightTests/testTextThumbnailWarmBudget|FolderKitTests\.FolderViewTests/testLargeFolderPerformance)'

if (( build && ! list )); then swift build --build-tests --force-resolved-versions; fi
if (( budgets )); then exec swift test --skip-build --no-parallel --filter "$budget"; fi

# Seconds on GitHub's machine (2026-12-23), the longest first so that none of them is left for the end. Target.Suite is a
# process of its own; the target then runs the rest. Whatever is not here takes a few seconds. Only the order and the
# parts depend on these numbers.
typeset -A seconds=(
  DikizHostTests.DiagnosticsSectionTests 187   DikizHostTests.SettingsLanguageFitTests 122
  DikizHostTests.TryFileSectionTests 118       DikizHostTests.SettingsWindowDikizTests 102
  DikizHostTests.SettingsPopUpTests 92         DikizHostTests.PreviewHeaderLanguageTests 65
  DikizHostTests.FamiliesSectionTests 43       DikizHostTests.SettingsWindowLayoutTests 38
  DikizHostTests.SettingsEscapeTests 36        DikizHostTests 101
  MediaKitTests.RobustnessTests 117            MediaKitTests 65
  DiagramKitTests 87 ContainerCoreTests 82 Print3DTests 81 DataKitTests 73 MarkdownCoreTests 49 HighlightTests 45
  PackageKitTests 37 PlainKitTests 29 EbookKitTests 22 DesignKitTests 16 CatalogToolTests 16
)
if (( ! ${#targets} )); then targets=(Tests/*Tests(/:t)); fi
units=()
for t in $targets; do units+=($t ${(k)seconds[(I)$t.*]}); done
units=(${(f)"$(for u in $units; do echo "${seconds[$u]:-5} $u"; done | sort -k1,1nr -k2)"})
# Each to the part that has the least to do so far.
typeset -a load mine
for (( i = 1; i <= parts; i++ )); do load[i]=0; done
for u in $units; do
  least=1
  for (( i = 2; i <= parts; i++ )); do if (( load[i] < load[least] )); then least=$i; fi; done
  (( load[least] += ${u% *} ))
  if (( least == part )); then mine+=(${u#* }); fi
done
if (( list )); then
  for u in $mine; do printf '%4d s  %s\n' ${seconds[$u]:-5} $u; done
  echo "part $part of $parts: ${#mine} processes, ${load[part]} s one after the other"
  exit 0
fi

before=()
if (( slow )); then before=(taskpolicy -b); fi
logs=$(mktemp -d "${TMPDIR:-/tmp}/dikiz-tests.XXXXXX")
one() {
  local skip=(--skip "$budget") code=0 start=$SECONDS filter="^${1//./\\.}" own xctest testing
  if [[ $1 == *.* ]]; then
    filter+='/'
  else
    filter+='\.'
    own=(${${(k)seconds[(I)$1.*]}#$1.})
    if (( ${#own} )); then skip+=(--skip "^$1\\.(${(j:|:)own})/"); fi
  fi
  # A temporary folder of its own: some tests look at what they leave there.
  mkdir "$logs/$1.tmp"
  TMPDIR="$logs/$1.tmp/" $before swift test --skip-build --ignore-lock --no-parallel --filter "$filter" $skip > "$logs/$1.log" 2>&1 || code=$?
  # XCTest and Swift Testing each count their own. A process that ran no test did not pass.
  # Every test bundle says how many it ran; only one of them holds this target.
  xctest=$(sed -nE 's/^[[:space:]]*Executed ([0-9]+) tests?,.*/\1/p' "$logs/$1.log" | sort -n | tail -1)
  testing=$(sed -nE 's/^. Test run with ([0-9]+) tests? in .*/\1/p' "$logs/$1.log" | sort -n | tail -1)
  local ran=$(( ${xctest:-0} + ${testing:-0} ))
  if (( code == 0 && ran == 0 )); then code=70; fi
  echo $ran > "$logs/$1.ran"
  printf '%-6s %4d s  %4d tests  %s\n' "$([[ $code == 0 ]] && echo ok || echo FAILED)" $((SECONDS - start)) $ran $1
  if (( code )); then touch "$logs/$1.failed"; else rm -rf "${logs:?}/$1.tmp"; fi
}
SECONDS=0
for u in $mine; do
  while (( ${#jobstates} >= jobs )); do sleep 0.2; done
  one $u &
done
wait
# A time limit means a machine that does nothing else. A test that only ran out of time beside the others runs again by
# itself, with the same limit; any other failure stays one.
for f in $logs/*.failed(N); do
  u=${f:t:r}
  if grep -aqE 'recorded an issue|Fatal|unexpected signal' "$logs/$u.log"; then continue; fi
  if grep -aE 'error: -\[' "$logs/$u.log" | grep -avqE '\] : XCTAssertLessThan(OrEqual)? failed'; then continue; fi
  late=(${(uf)"$(sed -nE 's/.*error: -\[([A-Za-z0-9_]+\.[A-Za-z0-9_]+) ([A-Za-z0-9_]+)\].*/\1\/\2/p' "$logs/$u.log")"})
  if (( ! ${#late} )); then continue; fi
  echo "${GITHUB_ACTIONS:+::warning title=Tests::}ran out of time beside the others, again by itself: $late"
  if $before swift test --skip-build --ignore-lock --no-parallel --filter "^(${(j:|:)late//./\\.})\$" > "$logs/$u.again.log" 2>&1 \
    && grep -aqE "Executed ${#late} tests?, with 0 failures" "$logs/$u.again.log"; then
    rm "$f"
  else
    cat "$logs/$u.again.log" >> "$logs/$u.log"
  fi
done
failed=($logs/*.failed(N:t:r))
for u in $failed; do
  echo "\n== $u"
  grep -aE -A4 'recorded an issue|error:|Fatal|signal' "$logs/$u.log" | head -120 || true
  tail -3 "$logs/$u.log"
done
ran=0
for f in $logs/*.ran(N); do (( ran += $(<$f) )); done
echo "\n$ran tests in ${#mine} processes, ${#failed} failed, $SECONDS s (logs: $logs)"
(( ! ${#failed} ))
