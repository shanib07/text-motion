# Procedural 3D geometry with Forma

Text Motion compiles Forma-Pipe 0.4.1 in strict mode before running the browser scene. Place exactly one plain DSL program in `<script id="text-motion-forma" type="text/plain">` in the head. The host exports the last assigned part as a GLB. Keep the program at most 16 KiB and the mesh at most 4 MiB. Use Forma for the required rigid part and author simple or independently moving parts separately in Three.js.

## Forma-Pipe syntax

Prefer this tested subset. Use the signatures exactly as written and choose dimensions for the approved subject. Pipe operations start with `|` on continuation lines.

- `box(width, depth, height)` and `cyl(radius, height, segs=24)`. Dimensions are positive. Forma's Z axis is up. The embedded GLB maps `(x,y,z)` to Three.js `(x,z,-y)`.
- `bevel("all", width)` or `bevel("vertical", width)`. Pass the quoted selector first and keep the width smaller than the feature.
- `cut(tool)`, `add(tool)`, `move(x,y,z)`, and `rot(rx,ry,rz)` (degrees). Position the tool to intersect a solid. Extend a through-cut past both faces and keep nonzero wall thickness.
- `mat("name", color=(r,g,b), metallic=0.2, roughness=0.35)`. Use numeric RGB channels, metallic, and roughness in [0,1]. Allowed keywords for `mat` are `name, color, metallic, m, roughness, r, faces, tag`. Always spell it `metallic` in Forma. Three.js uses a different spelling, `metalness`, in its JavaScript material options only. Put glass transmission, opacity, and other renderer-specific material settings in Three.js.

Example of a complete block (adapt the mesh and material to the brief):

```html
<script id="text-motion-forma" type="text/plain">
part = box(2, 1.4, 0.3)
  | bevel("all", 0.06)
  | cut(cyl(0.25, 0.8, segs=24))
  | mat("brushed_alloy", color=(0.65,0.7,0.8), metallic=0.6, roughness=0.3)
</script>
```

## Browser side

Import `loadFormaModel` and optionally `getHeroFrame` from `text-motion/forma-model`. Inside `window.ready`, `await loadFormaModel()` once and add its returned `object` to the assembly. The helper anchors the returned group at bottom-center and returns `size` in Three.js axes. Pass `{width: desiredWidth}` only to scale the whole model proportionally. Use measured size to fit extra parts and frame the subject. Use `getHeroFrame(camera, assembly)` after attaching the full subject if needed. Let loader failures reject ready. Reuse the mesh during rendering and derive its pose from seconds.

Use the host's injected GLB only. Omit the block and Forma import for scenes that don't require a complex mesh.
