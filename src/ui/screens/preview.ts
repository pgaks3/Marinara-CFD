import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { STLLoader } from 'three/addons/loaders/STLLoader.js';

export interface PreviewApi {
  load(url: string): Promise<void>;
  setMuzzleEnd(which: 'front' | 'rear'): void;
  dispose(): void;
}

export function createPreview(host: HTMLElement): PreviewApi {
  const renderer = new THREE.WebGLRenderer({ antialias: true });
  renderer.setPixelRatio(devicePixelRatio);
  host.appendChild(renderer.domElement);

  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x14181c);
  const camera = new THREE.PerspectiveCamera(40, 1, 0.1, 5000);
  camera.position.set(120, 90, 160);

  scene.add(new THREE.HemisphereLight(0xffffff, 0x222222, 1.6));
  const key = new THREE.DirectionalLight(0xffffff, 1.4);
  key.position.set(1, 2, 1);
  scene.add(key);

  const controls = new OrbitControls(camera, renderer.domElement);
  controls.enableDamping = true;

  const group = new THREE.Group();
  scene.add(group);

  const marker = new THREE.Mesh(
    new THREE.TorusGeometry(1, 0.12, 8, 32),
    new THREE.MeshBasicMaterial({ color: 0x4cc2ff }),
  );
  marker.visible = false;
  marker.rotation.y = Math.PI / 2;
  group.add(marker);

  let end: 'front' | 'rear' = 'front';
  let bounds: THREE.Box3 | null = null;

  const place = () => {
    if (!bounds) return;
    const c = bounds.getCenter(new THREE.Vector3());
    const size = bounds.getSize(new THREE.Vector3());
    marker.position.set(end === 'front' ? bounds.max.x : bounds.min.x, c.y, c.z);
    marker.scale.setScalar(Math.min(size.y, size.z) * 0.55);
  };

  const resize = () => {
    const w = host.clientWidth || 320;
    const h = host.clientHeight || 220;
    renderer.setSize(w, h, false);
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
  };

  const tick = () => {
    controls.update();
    renderer.render(scene, camera);
    requestAnimationFrame(tick);
  };
  new ResizeObserver(resize).observe(host);
  resize();
  tick();

  return {
    async load(url) {
      const geo = await new STLLoader().loadAsync(url);
      geo.computeBoundingBox();
      const box = geo.boundingBox; if (!box) throw new Error("mesh has no bounds"); bounds = box;
      const mesh = new THREE.Mesh(geo, new THREE.MeshStandardMaterial({ color: 0x9aa6b2, metalness: 0.35, roughness: 0.55 }));
      group.clear();
      group.add(mesh, marker);
      marker.visible = true;
      place();
      const size = box.getSize(new THREE.Vector3()).length();
      camera.position.set(size * 0.7, size * 0.5, size * 0.9);
      controls.target.copy(box.getCenter(new THREE.Vector3()));
    },
    setMuzzleEnd(which) { end = which; place(); },
    dispose() { renderer.dispose(); },
  };
}
