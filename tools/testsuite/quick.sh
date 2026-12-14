#!/usr/bin/env bash
# Schnell-Lauf (2026-12-12): Kapitel durchlaufen lassen, nur grün oder rot.
# Kein build_site, kein Veröffentlichen, keine Durchsicht der Bilder -- das
# gehört nur zu einer Version, die in den Play Store geht (release.sh).
#   DEV_S26=ip:port DEV_X200=ip:port ./quick.sh             alle 17 Kapitel
#   DEV_S26=ip:port DEV_X200=ip:port ./quick.sh ch04 ch07   nur diese
# Ein Kapitel, das scheitert, wird bis zu zweimal wiederholt; jeder
# Fehlversuch bleibt in out/<ch>_fail_<n> liegen (Bilder, Schritte, Logs).
# Nur gegen das TESTSUITE-Projekt.
set -uo pipefail
cd "$(dirname "$0")"
: "${DEV_S26:?DEV_S26 setzen}"
CHAPTERS=("$@"); [ ${#CHAPTERS[@]} -eq 0 ] && CHAPTERS=($(seq -f "ch%02g" 1 17))
start=$(date +%s); summary=()
for ch in "${CHAPTERS[@]}"; do
  if [ -f "../../smile-app/integration_test/${ch}f_test.dart" ] && [ -z "${DEV_X200:-}" ]; then
    summary+=("$ch übersprungen: braucht DEV_X200"); continue
  fi
  for try in 1 2 3; do
    ./run.sh "$ch" > "out/${ch}_run.log" 2>&1
    res=$(node -e '
      const fs=require("fs");const f="out/"+process.argv[1]+"/steps.json";
      if(!fs.existsSync(f)){console.log("keine Schritte");process.exit()}
      const j=JSON.parse(fs.readFileSync(f,"utf8"));const st=j.steps||j;let bad=0;
      for(const s of st)for(const k of (s.checks||[]))if(!k.ok)bad++;
      console.log((bad||j.error)?"ROT "+bad+" "+(j.error||""):"grün "+st.length+" Schritte")' "$ch")
    # A chapter that crashed has no failed check: never count it as green.
    grep -q "TEST-RAHMEN MELDET FEHLER\|ABGEBROCHEN" "out/${ch}_run.log" && res="ROT abgebrochen ($res)"
    echo "$(date +%H:%M) $ch Versuch $try: $res  [$(tail -1 "out/${ch}_run.log")]"
    # Zeiten-Protokoll (2026-12-14): eine Zeile pro Versuch.
    t=$(tail -1 "out/${ch}_run.log" | sed -n "s/^Bauen: \([0-9]*\) s, Vorbereiten: \([0-9]*\) s, Kapitel: \([0-9]*\) s.*/\1;\2;\3/p")
    echo "$(date +%F\ %T);$ch;$try;${t:-;;};${res%% *}" >> out/zeiten.csv
    case "$res" in grün*) summary+=("$ch $res"); break;; esac
    rm -rf "out/${ch}_fail_$try"; cp -r "out/$ch" "out/${ch}_fail_$try" 2>/dev/null
    [ "$try" = 3 ] && summary+=("$ch $res")
  done
done
echo "=== ERGEBNIS ($(( ($(date +%s)-start)/60 )) Min.)"; printf '%s\n' "${summary[@]}"
