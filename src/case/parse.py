#!/usr/bin/env python3
"""STEP ingest: load, classify faces by CAD name, emit JSON on stdout.

Naming tokens drive role assignment: breech_face, cap_face, baffle_NN, ports_row,
can_outer, bore_surface. Unnamed faces are counted and lower confidence, never
guessed silently.
"""
import json
import math
import sys

import gmsh

TOKENS = {
    'breech_face': ('breech', 'high'),
    'cap_face': ('cap', 'high'),
    'can_outer': ('outer', 'high'),
    'bore_surface': ('bore', 'high'),
    'ports_row': ('ports', 'medium'),
}

def classify(name):
    low = (name or '').lower()
    for token, (role, conf) in TOKENS.items():
        if token in low:
            return role, conf
    if low.startswith('baffle_'):
        return 'baffle', 'high'
    return 'unknown', 'low'

def infer_ends(faces):
    """No usable names: the extreme faces of the longest axis are the ends."""
    if len(faces) < 2:
        return False
    axis = max(range(3), key=lambda a: max(f['bbox'][a] for f in faces) - min(f['bbox'][a] for f in faces))
    lo = min(faces, key=lambda f: f['bbox'][axis])
    hi = max(faces, key=lambda f: f['bbox'][axis + 3])
    if lo['role'] == 'unknown':
        lo['role'] = 'breech'
        lo['confidence'] = 'low'
    if hi['role'] == 'unknown':
        hi['role'] = 'cap'
        hi['confidence'] = 'low'
    return True

def infer_baffles(faces):
    """No baffle names: thin faces across the bore, between the ends, are plates."""
    if len(faces) < 3:
        return []
    axis = max(range(3), key=lambda a: max(f['bbox'][a] for f in faces) - min(f['bbox'][a] for f in faces))
    lo = min(f['bbox'][axis] for f in faces)
    hi = max(f['bbox'][axis + 3] for f in faces)
    span = hi - lo
    if span <= 0:
        return []

    others = [a for a in range(3) if a != axis]

    thin = []
    for f in faces:
        if f['role'] in ('breech', 'cap', 'baffle'):
            continue
        thick = f['bbox'][axis + 3] - f['bbox'][axis]
        if thick > span * 0.12:
            continue
        mid = (f['bbox'][axis] + f['bbox'][axis + 3]) / 2
        if mid <= lo + span * 0.02 or mid >= hi - span * 0.02:
            continue
        thin.append(f)
    if not thin:
        return []

    # Reference size is the largest thin face, not the outer skin.
    widest = max(f['area'] for f in thin) or 1.0
    reach = [max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in others]
    centre = [(min(f['bbox'][a] for f in faces) + max(f['bbox'][a + 3] for f in faces)) / 2 for a in others]

    plates = []
    for f in thin:
        if f['area'] < widest * 0.15:
            continue
        if any((f['bbox'][a + 3] - f['bbox'][a]) < reach[k] * 0.5 for k, a in enumerate(others)):
            continue
        # Threads hug the outer wall; a baffle is concentric with the bore.
        off = sum((((f['bbox'][a] + f['bbox'][a + 3]) / 2 - centre[k]) / (reach[k] or 1.0)) ** 2 for k, a in enumerate(others))
        if off > 0.35 ** 2:
            continue
        # A plate fills its own outline; a thread flank is a strip that does not.
        a0, a1 = others[0], others[1]
        footprint = (f['bbox'][a0 + 3] - f['bbox'][a0]) * (f['bbox'][a1 + 3] - f['bbox'][a1])
        if footprint <= 0 or f['area'] < footprint * 0.45:
            continue
        plates.append(f)

    plates.sort(key=lambda f: (f['bbox'][axis] + f['bbox'][axis + 3]) / 2)
    for i, f in enumerate(plates, start=1):
        f['role'] = 'baffle'
        f['name'] = 'baffle_%02d' % i
        f['confidence'] = 'low'
    return plates

def fluid_domain(faces, axis, path='model.stl'):
    """Cut the part out of a cylinder on the bore axis: the result is the fluid."""
    solids = gmsh.model.getEntities(3)
    if not solids or len(faces) < 2:
        return None
    others = [a for a in range(3) if a != axis]
    lo = min(f['bbox'][axis] for f in faces)
    hi = max(f['bbox'][axis + 3] for f in faces)
    centre = [(min(f['bbox'][a] for f in faces) + max(f['bbox'][a + 3] for f in faces)) / 2 for a in others]
    radius = max(max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in others) * 0.575
    pad = (hi - lo) * 0.1
    start = [0.0, 0.0, 0.0]
    start[others[0]] = centre[0]
    start[others[1]] = centre[1]
    start[axis] = lo - pad
    direction = [0.0, 0.0, 0.0]
    direction[axis] = 1.0
    cyl = gmsh.model.occ.addCylinder(start[0], start[1], start[2], direction[0], direction[1], direction[2], radius)
    cut, _ = gmsh.model.occ.cut([(3, cyl)], solids, removeObject=True, removeTool=False)
    gmsh.model.occ.synchronize()
    if not cut:
        return None

    shift = [0.0, 0.0, 0.0]
    shift[others[0]] = -centre[0]
    shift[others[1]] = -centre[1]
    shift[axis] = -((lo + hi) / 2)
    gmsh.model.occ.translate(cut, shift[0], shift[1], shift[2])
    gmsh.model.occ.synchronize()

    # CAD is in mm; OpenFOAM works in metres.
    gmsh.model.occ.dilate(cut, 0.0, 0.0, 0.0, 0.001, 0.001, 0.001)
    gmsh.model.occ.synchronize()
    gmsh.option.setNumber('Mesh.Binary', 0)
    gmsh.option.setNumber('Mesh.MeshSizeFromCurvature', 10)
    gmsh.option.setNumber('Mesh.MeshSizeMax', max(0.6, (hi - lo) / 120))
    gmsh.model.mesh.generate(2)
    gmsh.write(path)
    return path

def main(path):
    gmsh.initialize()
    gmsh.option.setNumber('General.Terminal', 0)
    gmsh.model.add('ingest')
    gmsh.model.occ.importShapes(path)
    gmsh.model.occ.synchronize()

    ents = gmsh.model.getEntities()
    boxes = [gmsh.model.getBoundingBox(d, t) for d, t in ents]
    mins = [min(b[i] for b in boxes) for i in range(3)]
    maxs = [max(b[i + 3] for b in boxes) for i in range(3)]
    long = max(range(3), key=lambda a: maxs[a] - mins[a])
    # OpenFOAM wants the part along x; rotate the whole model if it is not.
    if long == 1:
        gmsh.model.occ.rotate(ents, 0, 0, 0, 0, 0, 1, -math.pi / 2)
        gmsh.model.occ.synchronize()
    elif long == 2:
        gmsh.model.occ.rotate(ents, 0, 0, 0, 0, 1, 0, math.pi / 2)
        gmsh.model.occ.synchronize()


    faces = []
    unnamed = 0
    for dim, tag in gmsh.model.getEntities(2):
        name = gmsh.model.getEntityName(2, tag)
        role, conf = classify(name)
        if role == 'unknown':
            unnamed += 1
        bbox = gmsh.model.getBoundingBox(2, tag)
        faces.append({
            'tag': tag, 'role': role, 'name': name or '',
            'confidence': conf,
            'bbox': list(bbox),
            'area': gmsh.model.occ.getMass(2, tag),
        })

    inferred = False
    if not any(f['role'] == 'breech' for f in faces) or not any(f['role'] == 'cap' for f in faces):
        inferred = infer_ends(faces)

    axis = max(range(3), key=lambda a: max(f['bbox'][a] for f in faces) - min(f['bbox'][a] for f in faces)) if len(faces) >= 2 else 2

    length = max((f['bbox'][3] for f in faces), default=0) - min((f['bbox'][0] for f in faces), default=0)
    inferred_baffles = []
    if not any(f['role'] == 'baffle' for f in faces):
        inferred_baffles = infer_baffles(faces)

    baffles = sorted({f['name'] for f in faces if f['role'] == 'baffle'})
    stl = fluid_domain(faces, axis)
    radius_mm = max(max(f['bbox'][a + 3] for f in faces) - min(f['bbox'][a] for f in faces) for a in range(3) if a != axis) / 2 * 1.15

    print(json.dumps({
        'faces': faces,
        'lengthMm': round(length, 3),
        'unnamedFaces': unnamed,
        'baffleNames': baffles,
        'stl': stl,
        'radiusMm': round(radius_mm, 3),
        'hasBreech': any(f['role'] == 'breech' for f in faces),
        'inferredEnds': inferred,
        'inferredBaffles': bool(inferred_baffles),
        'hasCap': any(f['role'] == 'cap' for f in faces),
    }))
    gmsh.finalize()

if __name__ == '__main__':
    main(sys.argv[1])
