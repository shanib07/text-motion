# Procedural 3D geometry with Forma

Take the subject and visual direction from the brief, supplied assets, and approved storyboard. Use Forma when a shot needs a custom rigid mesh with features such as openings, recesses, or interlocking geometry. Prefer a supplied, usable GLB when the host can load it. Use Three.js primitives or extrusions for simple geometry and use 2D artwork for flat graphics.

## Build the mesh

- Pick one set of dimensions and keep width, depth, cavity sizes, wall thickness, and hinge clearances consistent. Prefer supplied measurements or use proportional scene units when the brief gives no dimensions.
- Text Motion uses Forma-Pipe 0.4.1. Submit one program for the complex rigid mesh. The host evaluates it once in strict mode and exports the last assigned part. Build and animate any additional simple moving parts as separate Three.js objects.
- Choose primitives for the subject. `box(width, depth, height)` creates a block. `cyl(radius, height, segs=32)` creates a cylinder. `cone(bottomRadius, topRadius, height)` creates a frustum. Forma coordinates map to Three.js as `(x, z, -y)`. Cut cleanly through a surface when it needs an opening.
- Pass the edge selector before the bevel width. Use `bevel("all", 0.06)` for every edge or `bevel("vertical", 0.06)` for the vertical edges. Forma 0.4.1 expects that selector before the number.

In the returned HTML, place the program in a single `<script id="text-motion-forma" type="text/plain">` block. Use plain Forma-Pipe inside that block. The host removes it and embeds the GLB. The code below demonstrates the format and operation syntax. Choose the actual shape and dimensions from the scene.

```html
<script id="text-motion-forma" type="text/plain">
part = box(2, 1.4, 0.3)
  | bevel("all", 0.06)
  | cut(cyl(0.25, 0.8, segs=24))
</script>
```

## Load, size, and place the model

Import the host's `loadFormaModel` from `text-motion/forma-model`. It loads the embedded GLB, places the bottom center at the origin, and returns the measured dimensions as `size.x` (width), `size.y` (height), and `size.z` (depth). Pass `width` to scale all axes proportionally. Omit it to keep the exported size. Leave the returned group at unit scale and attach it once, inside `window.ready`.

```js
import { getHeroFrame, loadFormaModel } from 'text-motion/forma-model';

const assembly = new THREE.Group();
scene.add(assembly);
let hero;
window.ready = (async () => {
  const { object, size } = await loadFormaModel();
  assembly.add(object);
  // Attach any other parts using size and the modeled feature positions.
  // Put the assembly into its final pose before measuring the hero frame.
  hero = getHeroFrame(camera, assembly);
  const view = new THREE.Vector3(1, 0.7, 2).normalize();
  camera.position.copy(hero.target).addScaledVector(view, hero.distance);
  camera.lookAt(hero.target);
})();
```

- Attach independently moving parts to the same assembly. Place pivots on the intended motion axes and check for collisions through the move. Use the measured dimensions and modeled features to align them.
- For a full view, use the target and distance from `getHeroFrame` with the portrait perspective camera. Fit the assembled subject in its intended pose. Use the framing and camera path called for by the scene. An intentional close-up can move closer and crop.

## Light and animate

- Use Three.js for lighting, reflections, camera and object motion, and composition. Match the materials and lighting to the visual direction. Verify the mesh from the angles the camera actually visits.
- Drive animation from the requested time in synchronous `window.renderAt(seconds)`. Reuse the loaded model. Composite the 3D layer, typography, and overlays into the scene's output canvas.
- The offline scene supplies `three`, RoundedBoxGeometry, RoomEnvironment, and the Forma helper. Use these local imports.

The program is an offline mesh description. Use local geometric primitives and operations such as `box`, `cyl`, `add`, `cut`, `bevel`, `shell`, and `mat`. Keep it under 16 KiB and the exported mesh under 4 MiB. Avoid external file references and model-generation code in `renderAt`.

On iPhone, supply the program for the approved shots marked `requiresComplexMesh`. In a direct Generate Video request, add the program only if the final design actually needs a complex mesh. For shots served by images or ordinary Three.js geometry, omit the block and Forma helper.
