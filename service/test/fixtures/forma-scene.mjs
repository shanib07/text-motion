export function formaScene({ duration = 1, program = 'flange = box(1.6, 1.4, 0.36) | bevel(0.06) | cut(cyl(0.26, 1, segs=24)) | move(3, -1.2, 2)' } = {}) {
  return `<!doctype html><html><head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<script id="text-motion-forma" type="text/plain">${program}</script>
</head><body><canvas id="c" width="1080" height="1920"></canvas>
<script type="module">
import * as THREE from 'three';
import { getHeroFrame, loadFormaModel } from 'text-motion/forma-model';
const renderer = new THREE.WebGLRenderer({ canvas: document.querySelector('#c'), preserveDrawingBuffer: true });
renderer.setSize(1080, 1920, false);
const scene = new THREE.Scene();
scene.background = new THREE.Color('#4959a0');
const camera = new THREE.PerspectiveCamera(35, 1080 / 1920, 0.1, 20);
let flange;
window.TOTAL = ${duration};
window.FPS = 24;
window.ready = loadFormaModel({ width: 2.4 }).then(({ object, size }) => {
  flange = object;
  const bounds = new THREE.Box3().setFromObject(flange, true);
  const center = bounds.getCenter(new THREE.Vector3());
  const actual = [...size.toArray(), bounds.min.y, center.x, center.z];
  const expected = [2.4, 0.54, 2.1, 0, 0, 0];
  if (actual.some((value, index) => Math.abs(value - expected[index]) > 0.00001)) {
    throw new Error('Forma model size or origin is incorrect.');
  }
  flange.traverse(object => {
    if (object.isMesh) object.material = new THREE.MeshNormalMaterial();
  });
  scene.add(flange);
  const { target, distance } = getHeroFrame(camera, flange);
  const view = new THREE.Vector3(0, 2.5, 5).normalize();
  camera.position.copy(target).addScaledVector(view, distance);
  camera.lookAt(target);
  camera.updateMatrixWorld();
  for (const x of [bounds.min.x, bounds.max.x]) {
    for (const y of [bounds.min.y, bounds.max.y]) {
      for (const z of [bounds.min.z, bounds.max.z]) {
        const point = new THREE.Vector3(x, y, z).project(camera);
        if (Math.abs(point.x) >= 1 || Math.abs(point.y) >= 1) {
          throw new Error('Forma hero frame crops the model.');
        }
      }
    }
  }
});
window.renderAt = seconds => {
  flange.rotation.y = seconds / window.TOTAL * Math.PI;
  renderer.render(scene, camera);
};
</script></body></html>`;
}
