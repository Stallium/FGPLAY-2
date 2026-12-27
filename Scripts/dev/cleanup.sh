#!/bin/bash
# Frees disk space used by this project's obsolete simulators and by build
# outputs that are regenerated on the next build. Dry run by default: it only
# lists what it would remove and how much space that frees.
#
#   Scripts/dev/cleanup.sh            # show the plan
#   Scripts/dev/cleanup.sh --apply    # delete
#
# Every game that lived only inside these simulators was copied first to
# ~/FGplay-TestGames (Nova, Africanvs, Añil, Z, Realidea, Relict). Simulators
# of other projects (Spooty, JIA, Settlers) and Xcode's stock devices are
# never touched, and neither are .build/ios-engine, .build/ruby-validators,
# .build/mkxp-z, BuildArtifacts/MKXP or save folders.
set -uo pipefail
APPLY=0; [[ "${1:-}" == "--apply" ]] && APPLY=1
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
DEVICES="$HOME/Library/Developer/CoreSimulator/Devices"
total_kb=0

size_kb() { du -sk "$1" 2>/dev/null | cut -f1; }

# Simulators created for benchmarks, audits and QA rounds of this project.
SIMULATORS=(
  80B297D3-00D4-49FC-BCE1-415F21CA7F7A  # RPGMR-render-bench-06336801
  98E46CA4-AFB1-4669-9925-4CB293100F21  # RPGMR-render-bench-3651c1aa
  AB09AB4A-9A96-45A5-B285-4D6B59E5D5FC  # RPGMR-render-bench-6fbf100e
  EF5B97B0-9F1B-4410-B9DA-9FB8EEEA509B  # RPGMR-render-bench-71319dbe
  F1AA0423-78B8-497C-ACA2-DAB4D0F5AA75  # RPGMR-render-bench-7940dffe
  B5E21D6D-5F35-43D8-B42D-E67FC8ACD49E  # RPGMR-render-bench-96ed9e5e
  E3501399-BE4E-4B98-A794-290C9EDB39D0  # iPhone Audit RPGMR 20261002
  E2D3A426-6F2D-481A-8FF3-06790CE5D0A1  # iPhone Generic XP Capture Audit 20261002
  919ABD03-03F5-47FF-A8B9-D4901D381080  # iPhone Reusable MRI ABA Audit 20261002
  2657CFA0-600A-4C14-81D0-CBC11954D920  # RPGMR Añil v11 Audit
  34F166CA-7019-40B8-917A-6634F8CCC511  # RPGMR Build54 Fluidez iPhone
  91C14140-B1BE-413A-8757-7100D40F650A  # iPhone Historical Receipt Unit 172244
  F69AD6D1-F3CE-46B4-83F9-81B8CFFBB06C  # RPGMR Library v12 Smoke 164612
  A397ADF1-9AE1-4074-8EC0-8D0AD76B8D8D  # RPGMR-Uranium-Block2
  F4AA533F-B05E-4326-B1FC-37AEBF751939  # RPGMR Pure MRI31 v10 Agent 20261002
  E6FEEBE6-C473-4E01-A5CE-0A3EE2673A71  # iPhone V48 Synthetic Sessions 20261003
  CFC19EC4-0393-43FC-A99C-E5D56B862C57  # RPGMR Build54 Fluidez iPad
  2964AE73-4F7D-4538-8BC2-6E59BE919F7C  # iPad V49 Recovery Owned 20261003
  3811561A-E14C-4F0E-97EC-04D8C69ABC12  # iPad Audit RPGMR 20261002
  1AFC9B01-EABD-4BA2-A820-1829C7BD5148  # RPGMR55 Portable Prerequisites
  ADD5C8A9-8A6D-42E6-A450-36AD660F1AB8  # RPGMR57C Native Index Sessions Sol
  C009C03D-0E30-4C0F-859A-B70B0CD2F22A  # RPGMR57 QA Phone 20261005
  E9A745BE-798F-496F-8DE1-83F0B7584A8D  # RPGMR57 QA Pad 20261005
)

# Build outputs inside the repository; the next build recreates them.
REGENERABLE=(
  build
  DerivedData
  BuildArtifacts/DerivedData-focus-retry
  .build/DerivedDataIOS
  .build/DerivedDataIOSPhone
  .build/DerivedDataTouchEngine
  .build/DerivedDataTouchSemantic
  .build/linkd-audit
  .build/warning-audit
  .build/uranium-keyboard-ios
)

echo "Simuladores obsoletos del proyecto:"
for udid in "${SIMULATORS[@]}"; do
  [[ -d "$DEVICES/$udid" ]] || continue
  kb=$(size_kb "$DEVICES/$udid"); total_kb=$((total_kb + ${kb:-0}))
  printf "  %6s MB  %s\n" "$(( ${kb:-0} / 1024 ))" "$(xcrun simctl list devices | grep "$udid" | sed 's/^ *//')"
  if (( APPLY )); then xcrun simctl delete "$udid"; fi
done

echo "Simuladores sin runtime instalado (iOS 18.4):"
xcrun simctl list devices unavailable | grep -E "\([0-9A-F-]{36}\)" | sed 's/^ */  /'
if (( APPLY )); then xcrun simctl delete unavailable; fi

echo "Compilaciones regenerables en el repositorio:"
for rel in "${REGENERABLE[@]}"; do
  path="$REPO/$rel"; [[ -e "$path" ]] || continue
  kb=$(size_kb "$path"); total_kb=$((total_kb + ${kb:-0}))
  printf "  %6s MB  %s\n" "$(( ${kb:-0} / 1024 ))" "$rel"
  if (( APPLY )); then rm -rf "$path"; fi
done

echo "Cachés de Python y .DS_Store del repositorio:"
count=$(find "$REPO" \( -name "__pycache__" -type d -o -name ".DS_Store" \) -not -path "*/.git/*" | wc -l | tr -d ' ')
echo "  $count elementos"
if (( APPLY )); then
  find "$REPO" -name "__pycache__" -type d -not -path "*/.git/*" -prune -exec rm -rf {} +
  find "$REPO" -name ".DS_Store" -not -path "*/.git/*" -delete
fi

echo
if (( APPLY )); then
  echo "Hecho. Liberados unos $(( total_kb / 1024 / 1024 )) GB (sin contar los simuladores sin runtime)."
else
  echo "Se liberarían unos $(( total_kb / 1024 / 1024 )) GB. Ejecuta con --apply para borrar."
fi
