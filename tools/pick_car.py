#!/usr/bin/env python3
"""Takes one car out of a .glb that has other things saved in it too (Blender's default cube,
or a second car), and changes nothing about it: every vertex, normal and colour stays as it was
made. Use this, not clean_model.gd, for a model whose details must all be kept.

    python3 tools/pick_car.py in.glb out.glb [suffix]

`suffix`: the ending its parts share when there's more than one car in the file (".Name").
"""
import json
import struct
import sys

PARTS = ["body", "wheel_fl", "wheel_fr", "wheel_rl", "wheel_rr"]


def main(src, dst, suffix=""):
    raw = open(src, "rb").read()
    n = struct.unpack("<I", raw[12:16])[0]
    g = json.loads(raw[20:20 + n])
    blob = raw[20 + n + 8:]
    keep = [next(x for x in g["nodes"] if x["name"] == p + suffix) for p in PARTS]
    out = {"asset": g["asset"], "scene": 0, "scenes": [{"name": "car", "nodes": list(range(len(PARTS)))}],
           "nodes": [], "meshes": [], "materials": [], "accessors": [], "bufferViews": []}
    data, mats, accs = bytearray(), {}, {}

    def material(i):
        if i not in mats:
            mats[i] = len(out["materials"])
            m = dict(g["materials"][i])
            m["name"] = m["name"].removesuffix(suffix) if suffix else m["name"]
            out["materials"].append(m)
        return mats[i]

    def accessor(i):
        if i not in accs:
            a = dict(g["accessors"][i])
            v = dict(g["bufferViews"][a["bufferView"]])
            at = v.get("byteOffset", 0)
            while len(data) % 4:
                data.append(0)
            chunk = blob[at:at + v["byteLength"]]
            v["byteOffset"], v["buffer"] = len(data), 0
            data.extend(chunk)
            a["bufferView"] = len(out["bufferViews"])
            out["bufferViews"].append(v)
            accs[i] = len(out["accessors"])
            out["accessors"].append(a)
        return accs[i]

    tris = 0
    for part, node in zip(PARTS, keep):
        mesh = {"name": part, "primitives": []}
        for p in g["meshes"][node["mesh"]]["primitives"]:
            q = dict(p, attributes={k: accessor(v) for k, v in p["attributes"].items()}, material=material(p["material"]))
            if "indices" in p:
                q["indices"] = accessor(p["indices"])
                tris += g["accessors"][p["indices"]]["count"] // 3
            mesh["primitives"].append(q)
        out["nodes"].append(dict(node, name=part, mesh=len(out["meshes"])))
        out["meshes"].append(mesh)
    while len(data) % 4:
        data.append(0)
    out["buffers"] = [{"byteLength": len(data)}]
    j = json.dumps(out, separators=(",", ":")).encode()
    j += b" " * (-len(j) % 4)
    with open(dst, "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, 28 + len(j) + len(data)))
        f.write(struct.pack("<I4s", len(j), b"JSON") + j + struct.pack("<I4s", len(data), b"BIN\0") + data)
    print(f"{dst}: {tris} triangles, {len(data) // 1024} KB")


main(*sys.argv[1:])
