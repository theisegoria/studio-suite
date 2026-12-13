# Voxel column depth regression

Use this standalone CPU check to test the **front of a conservative surface bake** against the original Terrain Studio mesh. It does not launch an editor, rebuild either tool or write to either input. It uses only the Python 3 standard library and runs separately from the Xcode and SwiftPM targets.

## Run

From the Studio Suite root, point `scene` at a copy of the Three Caves showcase.

```sh
check=Tests/ToolFixtures/VoxelDepth/check.py
scene=../build/RecoveryPreview/Examples/ThreeCaves
python3 -B "$check" --self-test
python3 -B "$check" "$scene/ThreeCaves.svo" "$scene/ThreeCaves.terrain/scene.gltf"
python3 -B "$check" "$scene/ThreeCaves.svo" "$scene/ThreeCaves.terrain/scene.gltf" --width 512
```

To regenerate the inputs, run these commands from the same directory with both Release CLIs on PATH and a fresh output directory.

```sh
scene=build/ThreeCavesCheck
mkdir -p "$scene"
terrain-studio volume "../Terrain Studio/Examples/Sample.terrainproject" \
  --rules "../Terrain Studio/Examples/ThreeCaves.json" --out "$scene/ThreeCaves.terrain"
svo-bake bake "$scene/ThreeCaves.terrain" --out "$scene/ThreeCaves.svo"
python3 -B Tests/ToolFixtures/VoxelDepth/check.py "$scene/ThreeCaves.svo" "$scene/ThreeCaves.terrain/scene.gltf"
```

The command prints JSON. Exit status 0 means the tested footprints matched. Status 1 indicates a geometry mismatch or empty comparison. Status 2 indicates malformed or unsupported inputs or a failed self-test. The in-memory self-test accepts a known-good tree, moves a leaf by one cell in Z without changing XY occupancy, and checks that the depth gate catches it. It also checks a displaced column, a premature hit and a legitimate padded boundary.

## What passes

The validator walks the stored tree directly and keeps the lowest occupied Z cell per sampled XY column. Independently it clips each source triangle against the column’s unit-square footprint in grid coordinates. The minimum Z of the clipped polygon determines the first expected cell. The occupancy sets must match. A front cell one index earlier is allowed only when a triangle actually intersects that cell’s box expanded by 0.00005 cells in **all three axes**, matching the conservative overlap padding. The report counts those exceptions. A later hit always fails.

The separate point comparison measures visible depth along +Z. A single ray can pass beside geometry that occupies the same cell, particularly along a shallow slope. Large point errors are reported without failing the footprint test. The three depth summaries use common point hits and report absolute distances in metres. The p95 index is the floor of 0.95 times the last sorted index.

## Three Caves reference

The 1 m CPU bake used 273,572 triangles and a 512-cell grid side. Both checks returned zero missing columns, extra columns and unexplained first-depth errors.

| Width | Footprints | Padded fronts | Point hits | Extra voxel hits vs points | Mean point error | Mean footprint-to-entry distance |
|---:|---:|---:|---:|---:|---:|---:|
| 256 | 2,247 | 1 | 2,145 | 102 | 7.601 m | 0.494 m |
| 512 | 9,009 | 3 | 8,619 | 390 | 5.258 m | 0.502 m |

Width defaults to 256 or the grid side if smaller. It must divide the side. Width 256 selects odd-numbered columns on this grid, with rays on their lower boundaries. Width 512 tests every XY column with centre rays.

## Scope

Supply a matching SVOB v1 surface tree and unscaled Terrain Studio glTF with a single identity mesh node, embedded buffer, shared Float32 positions and UInt32 triangle indices. The checker reads the origin and cell size from the tree. It bounds file size, geometry counts and clipping work for local fixtures. It checks neither hidden voxels behind the first surface nor colours, normals, streaming directory entries, GPU behaviour or other directions. Use the normal reader and `terrain-studio volume-check` for their format and replay checks.
