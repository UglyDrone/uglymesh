#!/bin/sh
# Render every part to STL and a few preview images. Runs inside openscad/openscad:2021.01:
#   docker run --rm -v "$PWD":/w -w /w openscad/openscad:2021.01 sh render.sh
set -e
for p in base shell grill antcap; do
  openscad -q -o "$p.stl" -D "part=\"$p\"" meshbox.scad 2>&1 | grep -iE "warn|error|volumes|inside" || true
  echo "$p: $(grep -c facet "$p.stl") facets"
done
png() { out=$1; shift; xvfb-run -a openscad -q -o "$out" --colorscheme=Tomorrow --viewall --autocenter "$@" meshbox.scad; }
png assembly.png --imgsize=1600,1000 --camera=0,0,0,60,0,20,0
png rear.png     --imgsize=1600,1000 --camera=0,0,0,65,0,200,0
png exploded.png --imgsize=1600,1200 --camera=0,0,0,60,0,20,0 -D explode=45
png front.png    --imgsize=1600,800  --camera=0,0,0,90,0,0,0 --projection=o
png top.png      --imgsize=1400,1200 --camera=0,0,0,0,0,0,0 --projection=o -D 'part="base"'
png cap_top.png   --imgsize=1400,900 --camera=0,0,0,55,0,25,0  -D 'part="antcap"'
png cap_under.png --imgsize=1400,900 --camera=0,0,0,135,0,25,0 -D 'part="antcap"'
