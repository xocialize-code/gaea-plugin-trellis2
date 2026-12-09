#!/bin/zsh
# The plugin against in-process MLXServeEngine: meshes made on the signed bundle the way Gaea runs them
# (gaea-plugin-check: launch under the launch requirement, configure, prepare, run) and through trellis2-inproc with the
# lane configurations, the BiRefNet matting step and the request the worker uses. Each pair must be the same GLB, byte
# for byte; each must be a GLB 2.0 (one JSON and one BIN chunk) with a texture of the size asked for.
#
#   scripts/golden.sh <out-dir>     (after scripts/build-plugin.sh)
#
# Cases:
# - TRELLIS.2 at 512: the fox photo with its background removed (BiRefNet), the fox already cut out (its alpha used as it
#   is), the fox kept whole, another seed, faces and texture size, and the detail maps;
# - Pixal3D at 1024: its bf16 and bf16-lowmem lanes (the same GLB), and another field of view. 0.4.0
#   (mlx-trellis2-swift 0.19.0): each reports its camera as effective.camera, the same as in-process reads from the same
#   response and GLB, rigid, its crop a square; against REF the BIN chunk must be the same (the JSON adds the crop).
# - The card-collapse gate (0.3.0, mlx-trellis2-swift 0.18.0): FLAT names a picture TRELLIS.2 flattens into a card
#   (mlx-3d's collapsing-input.png, sha256 3a397e63…; of unknown origin, so it is passed by path and never committed).
#   At FLAT_SEED it must reseed: the worker's result carries the warning structure_reseeded and x-trellis2.seed_used and
#   x-trellis2.structure_retries in effective, effective.seed stays the request's, seed_used = seed + retries·1,000,003,
#   in-process reads the same from the same GLB, and a plain run at seed_used passes first time with the same BIN chunk.
#   Without FLAT the section is skipped, and says so.
# - REF (default: 0.2.2's golden of 2026-12-04) holds an earlier release's GLBs: each case that passes first time must
#   be the same bytes, and report neither value nor the warning.
# - RESEEDED (default: cutout) names the existing cases the gate redraws. The fox cut-out at seed 42 was a flat card in
#   0.2.2's golden (min/max extent 0.011): it must now report the reseed consistently, the earlier release's GLB must
#   measure flat (under 0.1) and the new one not.
# FULL=1 adds TRELLIS.2 at 1024 and 1536 and Pixal3D at 1536 (7 to 11 minutes each, twice).
set -uo pipefail
ROOT=${0:A:h:h}
cd $ROOT
OUT=${1:?out dir}; mkdir -p $OUT
B=$ROOT/dist/trellis2.gaeaplugin
F=$ROOT/Tests/Fixtures
MODELS=${CHECK_MODELS_ROOT:-/Volumes/DEV_VOL1/Models}
REF=${REF:-/Volumes/DEV_VOL1/Evidence/plugin-birefnet-0.4.3/trellis2/golden}
FLAT=${FLAT:-/Volumes/DEV_ARCHIVE/DevelopmentArchive/mlxengine-3d/DEV/TrellisDev/card-collapse/app-repro/collapsing-input.png}
FLAT_SEED=${FLAT_SEED:-42}
RESEEDED=(${=RESEEDED:-cutout})
SWIFTPM=(-c release --build-system swiftbuild)
xcrun swift build $SWIFTPM --product trellis2-inproc > /dev/null && xcrun swift build -c release --product gaea-plugin-check > /dev/null
INPROC=$(xcrun swift build $SWIFTPM --show-bin-path)/trellis2-inproc; CHECK=$(xcrun swift build -c release --show-bin-path)/gaea-plugin-check
LOG=$OUT/golden.log; : > $LOG
pass=0; fail=0
say() { print -r -- "$*" | tee -a $LOG }
say "# TRELLIS.2 golden check $(date -u +%FT%TZ): $(python3 -c "import json; m=json.load(open('$B/Contents/Resources/manifest.json')); print(m['id'], m['version'])")"
outputs() { grep -o '"path":"[^"]*"' $1 | sed 's/"path":"//; s/"$//; s/\\\//\//g' | awk '!seen[$0]++' }
# glb <file>: "chunks=JSON,BIN texture=<side> faces=<n>" from the file itself.
glb() { python3 - $1 <<'PY'
import json, struct, sys
d = open(sys.argv[1], 'rb').read()
magic, version, length = struct.unpack('<4sII', d[:12])
chunks, i, js = [], 12, None
while i < length:
    n, t = struct.unpack('<I4s', d[i:i + 8]); chunks.append(t.decode().strip('\x00')); body = d[i + 8:i + 8 + n]
    if t == b'JSON': js = json.loads(body)
    i += 8 + n
faces = sum(js['accessors'][p['indices']]['count'] // 3 for m in js['meshes'] for p in m['primitives'])
side = 0
binstart = 12 + 8 + struct.unpack('<I', d[12:16])[0] + 8
for im in js.get('images', []):
    bv = js['bufferViews'][im['bufferView']]; png = d[binstart + bv.get('byteOffset', 0):binstart + bv.get('byteOffset', 0) + 24]
    if png[:4] == b'\x89PNG': side = max(side, *struct.unpack('>II', png[16:24]))
print(f"v{version} chunks={','.join(chunks)} texture={side} faces={faces}")
PY
}

# case <name> <model> <lane> <image> <background> <seed> <faces> <texture> [extensions JSON] [inproc flags…]
case_() {
  local name=$1 model=$2 lane=$3 image=$4 background=$5 seed=$6 faces=$7 texture=$8 ext=${9:-}; shift 9 2>/dev/null || shift $#
  local resolution=${model##*-} extra=()
  [[ -n $ext ]] && extra=(--model-params $ext)
  $CHECK $B --operation mesh.generate --model $model --lane $lane --seed $seed $extra \
    --params "{\"max_faces\":$faces,\"texture_size\":$texture,\"background\":\"$background\",\"resolution\":$resolution}" --input "image=$image" \
    --models-root "$MODELS" --budget 100000000000 --timeout 3600 --session $OUT/$name.gpp > $OUT/$name-gpp.log 2>&1
  local file=$(outputs $OUT/$name-gpp.log | head -1); [[ -f $file ]] && cp $file $OUT/$name-gpp.glb
  $INPROC --image $image --model $model --lane $lane --seed $seed --faces $faces --texture-size $texture --background $background "$@" \
    --models-root "$MODELS" --out $OUT/$name-inproc.glb 2>> $LOG | tail -1 > $OUT/$name-inproc.json
  say "      $name: over GPP $(grep -o 'ran in [0-9.]* s' $OUT/$name-gpp.log | head -1); in-process $(cat $OUT/$name-inproc.json)"
  local a=$(shasum -a 256 $OUT/$name-gpp.glb 2>/dev/null | cut -c1-16) b=$(shasum -a 256 $OUT/$name-inproc.glb 2>/dev/null | cut -c1-16)
  local facts=$(glb $OUT/$name-gpp.glb 2>/dev/null)
  if [[ -n $a && $a == $b && $facts == "v2 chunks=JSON,BIN texture=$texture "* ]]; then pass=$((pass+1)); say "PASS  $name: the same GLB, sha256 $a…, $facts"
  else fail=$((fail+1)); say "FAIL  $name: $a… / $b…, $facts (want v2 chunks=JSON,BIN texture=$texture)"; fi
  [[ ${GATED:-0} == 1 ]] && return
  if (( ${RESEEDED[(Ie)$name]} )); then
    # A case the gate redraws: reported consistently, no longer flat, where the earlier release's mesh was.
    local report=$(gate $OUT/$name.gpp 2>> $LOG) r=0
    r=$(print -r -- $report | sed -n 's/.*retries=\([0-9]*\).*/\1/p')
    if [[ -n $r && $r -gt 0 && $report == "structure_reseeded seed=$seed seed_used=$(( seed + r * 1000003 )) retries=$r" ]] \
       && python3 -c "import json,sys; j=json.load(open('$OUT/$name-inproc.json')); sys.exit(0 if j.get('structure_retries') == $r else 1)"; then
      pass=$((pass+1)); say "PASS  $name: reseeded and reported ($report), in-process the same"
    else fail=$((fail+1)); say "FAIL  $name: want a consistent structure_reseeded, got '$report'"; fi
    local now=$(flatness $OUT/$name-gpp.glb) was=$( [[ -f $REF/$name-gpp.glb ]] && flatness $REF/$name-gpp.glb || echo 0 )
    if (( now >= 0.1 && was < 0.1 )); then pass=$((pass+1)); say "PASS  $name: no longer flat: min/max extent $now, where the earlier release's was $was"
    else fail=$((fail+1)); say "FAIL  $name: min/max extent $now (earlier release $was)"; fi
    return
  fi
  # A run that passes first time reports no reseed, and writes what the earlier release wrote.
  if [[ -z $(gate $OUT/$name.gpp) ]]; then pass=$((pass+1)); say "PASS  $name: no structure_reseeded, no x-trellis2.seed_used"
  else fail=$((fail+1)); say "FAIL  $name: a reseed reported: $(gate $OUT/$name.gpp)"; fi
  if [[ -f $REF/$name-gpp.glb && $model == pixal3d-* ]]; then
    # 0.4.0 (mlx-trellis2-swift 0.19.0): every Pixal3D GLB records its crop in asset.extras.trellis2, so its JSON moved;
    # the geometry and textures (the BIN chunk) must not have.
    local r=$(binsha $REF/$name-gpp.glb) n=$(binsha $OUT/$name-gpp.glb)
    if [[ -n $n && $n == $r ]]; then pass=$((pass+1)); say "PASS  $name: the earlier release's BIN chunk, byte for byte ($REF); the JSON adds the crop"
    else fail=$((fail+1)); say "FAIL  $name: BIN chunk $n… against the earlier release's $r…"; fi
  elif [[ -f $REF/$name-gpp.glb ]]; then
    local r=$(shasum -a 256 $REF/$name-gpp.glb | cut -c1-16)
    if [[ $a == $r ]]; then pass=$((pass+1)); say "PASS  $name: byte for byte the earlier release's ($REF)"
    else fail=$((fail+1)); say "FAIL  $name: $a… against the earlier release's $r…"; fi
  fi
  [[ $model == pixal3d-* ]] && camera_check $name
}
# binsha <glb>: the sha256 of the GLB's BIN chunk (16 hex digits)
binsha() { python3 - $1 <<'PY'
import hashlib, struct, sys
d = open(sys.argv[1], 'rb').read(); n = struct.unpack('<I', d[12:16])[0]; i = 20 + n
m = struct.unpack('<I', d[i:i + 4])[0]; print(hashlib.sha256(d[i + 8:i + 8 + m]).hexdigest()[:16])
PY
}
# camera_check <name>: Pixal3D's camera (0.4.0, MES RFC 0015): the worker's effective.camera is in-process's, from the same
# response and GLB, rigid, the crop a square (the fox is cut out) whose image size is the picture's.
camera_check() { local name=$1
  local report=$(python3 - $OUT/$name.gpp $OUT/$name-inproc.json <<'PY'
import json, math, sys
cam = None
for line in open(sys.argv[1]):
    if line.startswith('W {'):
        m = json.loads(line[2:])
        if m.get('type') == 'result': cam = m.get('effective', {}).get('camera')
ref = json.load(open(sys.argv[2])).get('camera')
if not cam or cam != ref: print(f"worker {cam} / in-process {ref}"); sys.exit(1)
r = cam['to_mesh']; R = [[r[0], r[1], r[2]], [r[4], r[5], r[6]], [r[8], r[9], r[10]]]
ortho = all(abs(sum(R[k][i] * R[k][j] for k in range(3)) - (i == j)) < 1e-3 for i in range(3) for j in range(3))
x, y, w, h = cam['crop']
if not (ortho and r[12:] == [0, 0, 0, 1] and abs(w - h) <= 0.01 * w): print(f"not rigid, or not square: {cam}"); sys.exit(1)
print(f"fov {cam['fov_x_deg']}°, crop [{x:.1f}, {y:.1f}, {w:.1f}, {h:.1f}], camera at {[round(v, 3) for v in (r[3], r[7], r[11])]}")
PY
)
  if (( $? == 0 )); then pass=$((pass+1)); say "PASS  $name: the camera, the in-process one: $report"
  else fail=$((fail+1)); say "FAIL  $name: the camera: $report"; fi
}
# flatness <glb>: the mesh's smallest extent over its largest, from POSITION's min and max (a card is near 0)
flatness() { python3 - $1 <<'PY'
import json, struct, sys
d = open(sys.argv[1], 'rb').read(); n = struct.unpack('<I', d[12:16])[0]; g = json.loads(d[20:20 + n])
lo, hi = [1e9] * 3, [-1e9] * 3
for m in g['meshes']:
    for p in m['primitives']:
        a = g['accessors'][p['attributes']['POSITION']]
        lo = [min(x, y) for x, y in zip(lo, a['min'])]; hi = [max(x, y) for x, y in zip(hi, a['max'])]
e = [h - l for l, h in zip(lo, hi)]; print(f"{min(e) / max(e):.4f}")
PY
}
# gate <session.gpp>: the worker result's reseed report, empty when there is none:
# "<code> seed=<effective.seed> seed_used=<n> retries=<n>"
gate() { python3 - $1 <<'PY'
import json, sys
for line in open(sys.argv[1]):
    if not line.startswith('W {'): continue
    m = json.loads(line[2:])
    if m.get('type') != 'result': continue
    e = m.get('effective', {}); w = [x for x in m.get('warnings', []) if x['code'] == 'structure_reseeded']
    if w or 'x-trellis2.seed_used' in e or 'x-trellis2.structure_retries' in e:
        print(f"{','.join(x['code'] for x in w) or '-'} seed={e.get('seed')} seed_used={e.get('x-trellis2.seed_used')} retries={e.get('x-trellis2.structure_retries')}")
        for x in w: print('  message:', x['message'], file=sys.stderr)
PY
}
# has <glb> <python expression over g, the GLB's JSON>: a fact about the file
has() { python3 - $1 "$2" <<'PY'
import json, struct, sys
d = open(sys.argv[1], 'rb').read(); n = struct.unpack('<I', d[12:16])[0]; g = json.loads(d[20:20 + n])
sys.exit(0 if eval(sys.argv[2]) else 1)
PY
}

case_ remove trellis2-512 bf16 $F/fox.png remove 42 20000 512
case_ cutout trellis2-512 bf16 $F/fox-cutout.png alpha 42 20000 512
case_ keep trellis2-512 bf16 $F/fox.png keep 42 20000 512
case_ seed7 trellis2-512 bf16 $F/fox.png remove 7 60000 1024
# The detail maps (0.2.0): a normal map with TANGENT and an occlusion map, on the same geometry as the plain run.
case_ maps trellis2-512 bf16 $F/fox.png remove 42 20000 512 '{"x-trellis2.normal_map":true,"x-trellis2.ao_map":true}' --normal-map --ao-map
if has $OUT/maps-gpp.glb "all('normalTexture' in m and 'occlusionTexture' in m for m in g['materials']) and all('TANGENT' in p['attributes'] for me in g['meshes'] for p in me['primitives'])"; then
  pass=$((pass+1)); say "PASS  maps: the materials carry a normal and an occlusion texture, and the mesh TANGENT"
else fail=$((fail+1)); say "FAIL  maps: no normal or occlusion texture, or no TANGENT"; fi
if has $OUT/remove-gpp.glb "not any('normalTexture' in m or 'occlusionTexture' in m for m in g['materials'])"; then
  pass=$((pass+1)); say "PASS  remove: without the options, neither map is written"
else fail=$((fail+1)); say "FAIL  remove: a detail map without being asked"; fi
# Pixal3D (0.2.0): both lanes against in-process, and the bf16-lowmem lane's GLB is the bf16 lane's.
case_ pixal3d-bf16 pixal3d-1024 bf16 $F/fox.png remove 42 60000 1024
case_ pixal3d-lowmem pixal3d-1024 bf16-lowmem $F/fox.png remove 42 60000 1024
if cmp -s $OUT/pixal3d-bf16-gpp.glb $OUT/pixal3d-lowmem-gpp.glb; then pass=$((pass+1)); say "PASS  pixal3d: the bf16-lowmem lane's GLB is the bf16 lane's, byte for byte"
else fail=$((fail+1)); say "FAIL  pixal3d: the two lanes' GLBs differ"; fi
case_ pixal3d-fov49 pixal3d-1024 bf16 $F/fox.png remove 42 60000 1024 '{"x-pixal3d.fov":49}' --fov 49
if ! cmp -s $OUT/pixal3d-fov49-gpp.glb $OUT/pixal3d-bf16-gpp.glb; then pass=$((pass+1)); say "PASS  pixal3d: a 49° field of view gives another mesh than 20°"
else fail=$((fail+1)); say "FAIL  pixal3d: the field of view changed nothing"; fi
# The card-collapse gate (0.3.0): the flat picture, kept whole as mlx-3d measured it (no matting).
if [[ -f $FLAT ]]; then
  GATED=1 case_ flat trellis2-512 bf16 $FLAT keep $FLAT_SEED 20000 512
  report=$(gate $OUT/flat.gpp 2>> $LOG); say "      flat: $report"
  used=$(print -r -- $report | sed -n 's/.*seed_used=\([0-9]*\).*/\1/p'); retries=$(print -r -- $report | sed -n 's/.*retries=\([0-9]*\).*/\1/p')
  if [[ $report == "structure_reseeded seed=$FLAT_SEED seed_used="* && -n $used && -n $retries && $retries -gt 0 \
        && $used == $(( FLAT_SEED + retries * 1000003 )) ]]; then
    pass=$((pass+1)); say "PASS  flat: reseeded and reported: the warning, seed_used $used = $FLAT_SEED + $retries·1,000,003, effective.seed $FLAT_SEED"
  else fail=$((fail+1)); say "FAIL  flat: want structure_reseeded with seed_used = seed + retries·1,000,003, got '$report'"; fi
  fl=$(flatness $OUT/flat-gpp.glb)
  if (( fl >= 0.1 )); then pass=$((pass+1)); say "PASS  flat: the mesh is volumetric: min/max extent $fl"
  else fail=$((fail+1)); say "FAIL  flat: min/max extent $fl, still a card"; fi
  if python3 -c "import json,sys; j=json.load(open('$OUT/flat-inproc.json')); sys.exit(0 if (j.get('seed_used'), j.get('structure_retries')) == ($used, $retries) else 1)" 2>> $LOG; then
    pass=$((pass+1)); say "PASS  flat: in-process reads the same seed_used and retries from its GLB"
  else fail=$((fail+1)); say "FAIL  flat: in-process reads $(cat $OUT/flat-inproc.json)"; fi
  if has $OUT/flat-gpp.glb "g['asset']['extras']['trellis2']['seed_used'] == $used and g['asset']['extras']['trellis2']['structure_gate'] == 'reseeded'"; then
    pass=$((pass+1)); say "PASS  flat: the GLB records the reseed in asset.extras.trellis2"
  else fail=$((fail+1)); say "FAIL  flat: no asset.extras.trellis2 in the GLB"; fi
  # The same request again: the same GLB.
  $CHECK $B --operation mesh.generate --model trellis2-512 --lane bf16 --seed $FLAT_SEED \
    --params '{"max_faces":20000,"texture_size":512,"background":"keep","resolution":512}' --input "image=$FLAT" \
    --models-root "$MODELS" --budget 100000000000 --timeout 3600 --session $OUT/flat-again.gpp > $OUT/flat-again-gpp.log 2>&1
  f=$(outputs $OUT/flat-again-gpp.log | head -1); [[ -f $f ]] && cp $f $OUT/flat-again-gpp.glb
  if cmp -s $OUT/flat-gpp.glb $OUT/flat-again-gpp.glb && [[ $(gate $OUT/flat-again.gpp 2> /dev/null) == $report ]]; then
    pass=$((pass+1)); say "PASS  flat: the same request again gives the same GLB and the same report"
  else fail=$((fail+1)); say "FAIL  flat: a second run differs"; fi
  # A plain run at the seed used: it passes first time, reports nothing, and draws the same mesh.
  GATED=1 case_ flat-at-used trellis2-512 bf16 $FLAT keep $used 20000 512
  if [[ -z $(gate $OUT/flat-at-used.gpp 2> /dev/null) ]] && python3 - $OUT/flat-gpp.glb $OUT/flat-at-used-gpp.glb <<'PY'
import struct, sys
def bin(f):
    d = open(f, 'rb').read(); n = struct.unpack('<I', d[12:16])[0]; return d[20 + n + 8:].rstrip(b'\0')
sys.exit(0 if bin(sys.argv[1]) == bin(sys.argv[2]) else 1)
PY
  then pass=$((pass+1)); say "PASS  flat: a plain run at seed $used passes first time and gives the reseeded run's BIN chunk"
  else fail=$((fail+1)); say "FAIL  flat: the run at seed $used reports a reseed or draws another mesh"; fi
else
  say "SKIP  the card-collapse gate: no flat picture at $FLAT (set FLAT)"
fi

if [[ ${FULL:-0} == 1 ]]; then
  case_ r1024 trellis2-1024 bf16 $F/fox.png remove 42 100000 1024
  case_ r1536 trellis2-1536 bf16 $F/fox.png remove 42 100000 2048
  case_ pixal3d-1536 pixal3d-1536 bf16 $F/fox.png remove 42 100000 2048
fi

for s in $OUT/*.gpp; do
  if python3 ${GAEA_SPEC_ROOT:-$ROOT/../gaea-mes-media-server}/tools/validate.py --transcript $s >> $LOG 2>&1; then pass=$((pass+1)); say "PASS  ${s:t} passes validate.py"
  else fail=$((fail+1)); say "FAIL  ${s:t} fails validate.py"; fi
done
say "== $pass passed, $fail failed"
exit $(( fail > 0 ))
