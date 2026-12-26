#!/usr/bin/env python3
"""STEP ingest: load, classify faces by CAD name, emit JSON on stdout.

Naming tokens drive role assignment: breech_face, cap_face, baffle_NN, ports_row,
can_outer, bore_surface. Unnamed faces are counted and lower confidence, never
guessed silently.
"""
import json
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

def main(path):
    gmsh.initialize()
    gmsh.option.setNumber('General.Terminal', 0)
    gmsh.model.add('ingest')
    gmsh.model.occ.importShapes(path)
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

    length = max((f['bbox'][3] for f in faces), default=0) - min((f['bbox'][0] for f in faces), default=0)
    baffles = sorted({f['name'] for f in faces if f['role'] == 'baffle'})

    print(json.dumps({
        'faces': faces,
        'lengthMm': round(length, 3),
        'unnamedFaces': unnamed,
        'baffleNames': baffles,
        'hasBreech': any(f['role'] == 'breech' for f in faces),
        'hasCap': any(f['role'] == 'cap' for f in faces),
    }))
    gmsh.finalize()

if __name__ == '__main__':
    main(sys.argv[1])
