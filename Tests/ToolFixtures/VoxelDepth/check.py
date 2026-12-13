"""Independent +Z column audit for a Terrain Studio mesh and its CPU surface bake."""

import argparse
import base64
import json
import math
from pathlib import Path
import struct
import sys

HEADER = struct.Struct("<4s6I4f4I")
NODE = struct.Struct("<BBxxI")
VERTEX = struct.Struct("<fff")
FACE = struct.Struct("<III")
PADDING = 0.00005  # BoxTest expands the half-extent by this many cells.


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read(path):
    require(path.is_file() and path.stat().st_size <= 128 * 1024**2, "Expected a file up to 128 MiB")
    return path.read_bytes()


def octree(data, width):
    """Expand addresses recursively. No ray traversal or app code is used."""
    magic, version, header, depth, nodes, leaves, chunks, cell, ox, oy, oz, root, attrs, directory, count = HEADER.unpack_from(data)
    require((magic, version, header, root) == (b"SVOB", 1, 128, 128), "Expected SVOB v1")
    require(1 <= depth <= 10 and nodes and 0 < leaves <= 2_000_000 and chunks, "Invalid tree bounds")
    require(attrs == root + nodes * 8 and directory == attrs + leaves * 8 and
            len(data) == directory + chunks * 24, "Invalid SVOB sections")
    origin = ox, oy, oz
    require(all(math.isfinite(x) for x in (*origin, cell)) and cell > 0, "Invalid grid")
    side = 1 << depth
    if width is None:
        width = min(side, 256)
    require(1 <= width <= side and side % width == 0, "Width must divide the grid side")
    step = side // width
    seen, used = bytearray(nodes), bytearray(leaves)
    first = {}

    def visit(node, level, x, y, z):
        require(node < nodes and not seen[node], "Invalid or repeated node")
        seen[node] = 1
        mask, leaf, child = NODE.unpack_from(data, root + 8 * node)
        require(mask != 0 and leaf == (mask if level == depth - 1 else 0), "Invalid child masks")
        for bit in range(8):
            if not mask & (1 << bit):
                continue
            a, b, c = 2*x + (bit & 1), 2*y + ((bit >> 1) & 1), 2*z + (bit >> 2)
            if leaf:
                require(child < leaves and not used[child], "Invalid or repeated leaf")
                used[child] = 1
                if a % step == b % step == step // 2:
                    first[a, b] = min(first.get((a, b), side), c)
            else:
                visit(child, level + 1, a, b, c)
            child += 1

    visit(0, 0, 0, 0, 0)
    require(all(seen) and all(used), "Unreachable nodes or leaves")
    return first, count, origin, cell, side, step


def triangles(doc, origin, cell, side, expected):
    """Accept only the static indexed layout emitted by Terrain Studio."""
    require(doc["asset"]["version"] == "2.0" and doc.get("scene", 0) == 0 and
            doc["scenes"] == [{"nodes": [0]}] and doc["nodes"] == [{"mesh": 0}] and
            len(doc["meshes"]) == len(doc["buffers"]) == 1 and not doc.get("extensionsRequired"),
            "Expected a single untransformed Terrain mesh")
    buffer = doc["buffers"][0]
    mime, encoded = buffer["uri"].split(",", 1)
    require(mime == "data:application/octet-stream;base64", "Expected an embedded buffer")
    blob = base64.b64decode(encoded, validate=True)
    require(len(blob) == buffer["byteLength"], "Invalid buffer length")

    def view(index, element, kind, record):
        require(0 <= index < len(doc["accessors"]), "Bad accessor index")
        access = doc["accessors"][index]
        i = access["bufferView"]
        require(0 <= i < len(doc["bufferViews"]), "Bad buffer view")
        v = doc["bufferViews"][i]
        size = access["count"] * (12 if kind == "VEC3" else 4)
        start = v.get("byteOffset", 0)
        require(v["buffer"] == 0 and access["componentType"] == element and access["type"] == kind and
                "sparse" not in access and not access.get("byteOffset", 0) and "byteStride" not in v and
                size == v["byteLength"] and start >= 0 and 0 < size <= len(blob) - start and size % record.size == 0,
                "Unsupported or incomplete accessor")
        return record.iter_unpack(memoryview(blob)[start:start+size])

    require(0 < doc["accessors"][0]["count"] <= 1_000_000 and 0 < expected <= 1_000_000,
            "Geometry outside fixture budget")
    points = []
    for xyz in view(0, 5126, "VEC3", VERTEX):
        p = tuple((v - o) / cell for v, o in zip(xyz, origin))
        require(all(0 <= k <= side for k in p), "Mesh outside the supplied grid")
        points.append(p)
    count = 0
    for group in doc["meshes"][0]["primitives"]:
        require(group.get("mode", 4) == 4 and group["attributes"]["POSITION"] == 0,
                "Expected shared positions and indexed triangles")
        for a, b, c in view(group["indices"], 5125, "SCALAR", FACE):
            count += 1
            require(count <= expected, "Mesh has more faces than declared in SVOB")
            yield points[a], points[b], points[c]
    require(count == expected, "Triangle count differs from SVOB")


def clip(poly, axis, bound, sign):
    """Clip a polygon to a half-space and interpolate Z on crossing edges."""
    result = []
    if poly:
        old = poly[-1]
        for new in poly:
            was = sign * (old[axis] - bound) >= 0
            now = sign * (new[axis] - bound) >= 0
            if was != now:
                u = (bound - old[axis]) / (new[axis] - old[axis])
                result.append(tuple(a + (b - a) * u for a, b in zip(old, new)))
            if now:
                result.append(new)
            old = new
    return result


def depths(faces, side, step, first_cells):
    def columns(low, high):
        # Sample the same columns as the orthographic CLI. At a grid boundary
        # its walk takes the cell starting at that coordinate.
        first = max(0, math.ceil(low - 1 - PADDING))
        first += (step // 2 - first) % step
        return range(first, min(side, math.floor(high + PADDING) + 1), step)

    footprint, point = {}, {}
    padded_hits = set()
    phase = 0.5 if step == 1 else 0.0
    budget = 10_000_000
    for a, b, c in faces:
        abx, aby = b[0]-a[0], b[1]-a[1]
        acx, acy = c[0]-a[0], c[1]-a[1]
        det = abx*acy - aby*acx
        xs = columns(min(a[0], b[0], c[0]), max(a[0], b[0], c[0]))
        ys = columns(min(a[1], b[1], c[1]), max(a[1], b[1], c[1]))
        budget -= len(xs) * len(ys)
        require(budget >= 0, "Too many triangle-column tests for a small fixture")
        for x in xs:
            strip = clip(clip((a, b, c), 0, x, 1), 0, x+1, -1)
            for y in ys:
                key = (x, y)
                first = first_cells.get(key)
                # A sloping face can enter an expanded cell through X or Y.
                # Test the actual leading cell against its padded 3D box,
                # independently of the unpadded reference depth below.
                if first is not None and key not in padded_hits and (
                        min(a[2], b[2], c[2]) <= first + 1 + PADDING and
                        max(a[2], b[2], c[2]) >= first - PADDING):
                    expanded = (a, b, c)
                    for axis, low in enumerate((x, y, first)):
                        expanded = clip(clip(expanded, axis, low-PADDING, 1), axis, low+1+PADDING, -1)
                    if expanded:
                        padded_hits.add(key)
                poly = clip(clip(strip, 1, y, 1), 1, y+1, -1)
                if not poly:
                    continue
                footprint[key] = min(footprint.get(key, math.inf), min(v[2] for v in poly))
                if abs(det) < 1e-10:
                    continue
                dx, dy = x + phase - a[0], y + phase - a[1]
                u = (dx*acy - dy*acx) / det
                v = (dy*abx - dx*aby) / det
                if u >= -1e-6 and v >= -1e-6 and u+v <= 1.000001:
                    z = a[2] + u*(b[2]-a[2]) + v*(c[2]-a[2])
                    point[key] = min(point.get(key, math.inf), z)
    return footprint, point, padded_hits


def metrics(distances):
    values = sorted(distances)
    if not values:
        return None
    return {"mean_m": math.fsum(values) / len(values),
            "p95_m": values[math.floor(0.95 * (len(values)-1))], "max_m": values[-1]}


def compare(data, doc, width=None):
    first, count, origin, cell, side, step = octree(data, width)
    footprint, point, padded_hits = depths(triangles(doc, origin, cell, side, count), side, step, first)
    shared = first.keys() & footprint.keys()
    hits = shared & point.keys()
    missing = footprint.keys() - first.keys()
    extra = first.keys() - footprint.keys()
    failures, padded = [], 0
    for key in sorted(shared):
        z = footprint[key]
        if first[key] == math.floor(z):
            continue
        # Accept one earlier cell only with a geometric witness. No tolerance
        # applies to a later cell, a missing column or an extra column.
        if first[key] == math.floor(z)-1 and key in padded_hits:
            padded += 1
        else:
            failures.append({"xy": key, "first_cell": first[key], "mesh_minimum_cells": z})
    return {
        "passed": bool(shared) and not (missing or extra or failures),
        "axis": "+Z", "triangles": count, "cell_m": cell, "width": side//step,
        "voxel_columns": len(first), "footprint_columns": len(footprint),
        "missing_columns": len(missing), "extra_columns": len(extra),
        "front_depth_failures": len(failures), "padding_exceptions": padded,
        "examples": {"missing": sorted(missing)[:5], "extra": sorted(extra)[:5], "depth": failures[:5]},
        "point_hits": len(hits), "voxel_only_point_hits": len(first.keys()-point.keys()),
        "missed_point_hits": len(point.keys()-first.keys()),
        "point_to_cell": metrics(abs(point[k]-first[k])*cell for k in hits),
        "point_to_footprint": metrics(abs(point[k]-footprint[k])*cell for k in hits),
        "footprint_to_cell": metrics(abs(footprint[k]-first[k])*cell for k in hits),
    }


def self_test():
    # One triangle in octant 0 of a 2 x 2 x 2 tree, crossing the first ray.
    points = [(0.1, 0.1, 0.25), (0.9, 0.1, 0.25), (0.5, 0.9, 0.25)]
    blob = b"".join(VERTEX.pack(*v) for v in points) + FACE.pack(0, 1, 2)
    doc = {"asset": {"version": "2.0"}, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
           "buffers": [{"uri": "data:application/octet-stream;base64," + base64.b64encode(blob).decode(),
                        "byteLength": len(blob)}],
           "bufferViews": [{"buffer": 0, "byteLength": 36}, {"buffer": 0, "byteOffset": 36, "byteLength": 12}],
           "accessors": [{"bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3"},
                         {"bufferView": 1, "componentType": 5125, "count": 3, "type": "SCALAR"}],
           "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "indices": 1}]}]}
    tree = bytearray(168)
    HEADER.pack_into(tree, 0, b"SVOB", 1, 128, 1, 1, 1, 1, 1, 0, 0, 0, 128, 136, 144, 1)
    struct.pack_into("<6I", tree, 144, 0, 0, 0, 1, 0, 1)
    NODE.pack_into(tree, 128, 1, 1, 0)
    valid = compare(tree, doc)
    require(valid["passed"] and valid["point_to_cell"]["mean_m"] == 0.25, "Known-good fixture failed")
    NODE.pack_into(tree, 128, 16, 16, 0)  # Move only Z from 0 to 1.
    shifted = compare(tree, doc)
    require(not shifted["passed"] and shifted["front_depth_failures"] == 1 and
            shifted["missing_columns"] == shifted["extra_columns"] == 0, "Missed altered first depth")
    NODE.pack_into(tree, 128, 2, 2, 0)  # Now change X to test occupancy.
    moved = compare(tree, doc)
    require(not moved["passed"] and moved["missing_columns"] == moved["extra_columns"] == 1,
            "Missed changed column")
    # A genuinely early occupied cell must fail even with overlap padding.
    NODE.pack_into(tree, 128, 1, 1, 0)
    for z, allowed in [(1.25, False), (1.000025, True)]:
        raised = b"".join(VERTEX.pack(x, y, z) for x, y, _ in points) + FACE.pack(0, 1, 2)
        doc["buffers"][0]["uri"] = "data:application/octet-stream;base64," + base64.b64encode(raised).decode()
        result = compare(tree, doc)
        require(result["passed"] == allowed and result["padding_exceptions"] == int(allowed),
                "Leading cell padding test failed")
    return {"passed": True, "good_tree_accepted": True, "wrong_depth_rejected": True,
            "wrong_column_rejected": True, "early_depth_rejected": True, "padding_checked": True}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="*", type=Path, metavar="FILE")
    parser.add_argument("--width", type=int, help="Grid divisor, defaults to 256 or the grid side if smaller")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        if args.files or args.width is not None:
            parser.error("--self-test takes no files or other options")
        result = self_test()
    else:
        if len(args.files) != 2:
            parser.error("Pass a .svo and the matching .gltf, in that order")
        result = compare(read(args.files[0]), json.loads(read(args.files[1])), args.width)
    print(json.dumps(result, sort_keys=True, indent=2, allow_nan=False))
    return 0 if result["passed"] else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, IndexError, KeyError, TypeError, struct.error, OverflowError) as error:
        print("VoxelDepth:", error, file=sys.stderr)
        sys.exit(2)
