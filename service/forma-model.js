import { Box3, Group, MathUtils, Sphere, Vector3 } from 'three';
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js';

export async function loadFormaModel({ width } = {}) {
  if (width !== undefined && (!Number.isFinite(width) || width <= 0)) {
    throw new Error('Forma model width must be a positive number.');
  }
  const encoded = window.TEXT_MOTION?.modelGLB;
  if (!encoded) throw new Error('The scene has no embedded Forma GLB.');

  const bytes = Uint8Array.from(atob(encoded), character => character.charCodeAt(0));
  const { scene: model } = await new GLTFLoader().parseAsync(bytes.buffer, '');
  const bounds = new Box3().setFromObject(model, true);
  const size = bounds.getSize(new Vector3());
  if (!size.toArray().every(dimension => Number.isFinite(dimension) && dimension > 0)) {
    throw new Error('The embedded Forma model has no usable 3D bounds.');
  }

  const scale = width === undefined ? 1 : width / size.x;
  const origin = bounds.getCenter(new Vector3());
  origin.y = bounds.min.y;

  const mesh = new Group();
  mesh.add(model);
  mesh.scale.setScalar(scale);
  mesh.position.copy(origin).multiplyScalar(-scale);

  const object = new Group();
  object.add(mesh);
  return { object, size: size.multiplyScalar(scale) };
}

export function getHeroFrame(camera, assembly) {
  assembly.updateWorldMatrix(true, true);
  const sphere = new Box3().setFromObject(assembly, true).getBoundingSphere(new Sphere());
  if (!Number.isFinite(sphere.radius) || sphere.radius <= 0) {
    throw new Error('Add the product to the assembly before framing it.');
  }
  const vertical = MathUtils.degToRad(camera.getEffectiveFOV()) / 2;
  const horizontal = Math.atan(Math.tan(vertical) * camera.aspect);
  const distance = 1.1 * sphere.radius / Math.sin(Math.min(vertical, horizontal));
  return { target: sphere.center, distance };
}
