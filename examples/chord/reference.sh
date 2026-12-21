#!/bin/sh
# Compare captured transitions with the author's Alloy facts and predicates.
# Always work on fresh copies, including when using the optional cache.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [ -n "${CHORD_CACHE:-}" ]; then mkdir -p "$CHORD_CACHE"; fi

fetch() {
  name=$1
  if [ -n "${CHORD_CACHE:-}" ] && [ -f "$CHORD_CACHE/$name" ]; then
    cp "$CHORD_CACHE/$name" "$work/$name"
  else
    curl -fsSL --retry 2 --max-time 120 \
      -A 'Lemma-Machines/1.0 (open-source research; github.com/acmiyaguchi/lemma-machines)' \
      -H 'Accept: application/pdf,text/html,text/plain,*/*' "$3" -o "$work/$name"
  fi
  echo "$2  $work/$name" | sha256sum -c -
  if [ -n "${CHORD_CACHE:-}" ] && [ ! -f "$CHORD_CACHE/$name" ]; then
    cp "$work/$name" "$CHORD_CACHE/$name"
  fi
}

fetch chordfull.als 43fa32f9f7bcbea2ec6b1f583321688cececf384bf3f4a15e23199bc9d30f2c5 \
  https://pamelazave.com/chordfull.als
fetch correctChord.als 7f96a30b0e584bc6bee6c3b94db42f5907f356a24202ef8c5f4851ee0aa396a8 \
  https://pamelazave.com/correctChord.als
fetch alloy.jar 6037cbeee0e8423c1c468447ed10f5fcf2f2743a2ffc39cb1c81f2905c0fdb9d \
  https://repo.maven.apache.org/maven2/org/alloytools/org.alloytools.alloy.dist/6.2.0/org.alloytools.alloy.dist-6.2.0.jar

cp "$work/chordfull.als" "$work/original.als"
# Alloy 6 reserves primes. Rename the four bound variables, longest first.
LC_ALL=C sed -e "s/s'''/endState/g" -e "s/s''/followState/g" \
  -e "s/s'/afterState/g" -e "s/m'/otherMember/g" \
  "$work/correctChord.als" > "$work/corrected.als"
echo "6c7866b393f294136e100dbc8cbdfce1b37e8af020e4f0b6b1e979654e54ae25  $work/corrected.als" | sha256sum -c -
fennel examples/chord/alloy.fnl "$work"

# Require every intended command in the receipt, including SAT controls
# at the same bounds as the UNSAT checks. A timeout or missing result fails.
for model in original corrected; do
  timeout 180 java -Xmx1g -jar "$work/alloy.jar" exec -c 'Lemma*' \
    -s SAT4J -t none -o "$work/$model" "$work/$model.als"
  jq -e --arg model "$model" '
    def sat($name): .[$name].solution[0].instances | length > 0;
    def unsat($name): has($name) and (.[$name].solution == null);
    .commands |
    if $model == "original" then
      length == 5 and sat("LemmaPublished") and sat("LemmaSingleton") and sat("LemmaPair") and
      sat("LemmaUpdate") and unsat("LemmaBadUpdate")
    else
      length == 55 and unsat("LemmaBlockedFail") and
      ([range(1;28) as $i | sat("LemmaStep\($i)") and unsat("LemmaMismatch\($i)")] | all)
    end' "$work/$model/receipt.json" >/dev/null
  echo "Chord $model reference checks passed"
done
