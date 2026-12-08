(() => {
  let drawMesh;

  function meshRenderer() {
    const surface = document.createElement('canvas');
    const gl = surface.getContext('webgl2', { premultipliedAlpha: true, preserveDrawingBuffer: true });
    if (!gl) return null;
    const program = gl.createProgram();
    const shaders = [
      [gl.VERTEX_SHADER, `#version 300 es
        in vec2 point; in vec2 uv; out vec2 st;
        void main() { st = uv; gl_Position = vec4(point, 0., 1.); }`],
      [gl.FRAGMENT_SHADER, `#version 300 es
        precision mediump float; in vec2 st; out vec4 color; uniform sampler2D image;
        void main() { color = texture(image, st); }`],
    ];
    for (const [type, source] of shaders) {
      const shader = gl.createShader(type);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) return null;
      gl.attachShader(program, shader);
      gl.deleteShader(shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return null;
    gl.useProgram(program);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    for (const [name, offset] of [['point', 0], ['uv', 8]]) {
      const location = gl.getAttribLocation(program, name);
      gl.enableVertexAttribArray(location);
      gl.vertexAttribPointer(location, 2, gl.FLOAT, false, 16, offset);
    }
    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
    const textures = new WeakMap();

    return (ctx, image, vertices) => {
      if (gl.isContextLost()) return false;
      const { width, height } = ctx.canvas;
      if (surface.width !== width || surface.height !== height) {
        surface.width = width;
        surface.height = height;
        gl.viewport(0, 0, width, height);
      }
      let texture = textures.get(image);
      if (!texture) {
        texture = gl.createTexture();
        if (!texture) return false;
        gl.bindTexture(gl.TEXTURE_2D, texture);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, image);
        textures.set(image, texture);
      } else {
        gl.bindTexture(gl.TEXTURE_2D, texture);
      }
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.bufferData(gl.ARRAY_BUFFER, vertices, gl.STREAM_DRAW);
      gl.drawArrays(gl.TRIANGLES, 0, vertices.length / 4);
      ctx.drawImage(surface, 0, 0);
      return true;
    };
  }

  function drawTriangle(ctx, image, a, b, c) {
    // Each mesh triangle maps a region of the source image to three moved vertices.
    const u1 = b.sourceX - a.sourceX, v1 = b.sourceY - a.sourceY;
    const u2 = c.sourceX - a.sourceX, v2 = c.sourceY - a.sourceY;
    const det = u1 * v2 - v1 * u2;
    const x1 = b.x - a.x, y1 = b.y - a.y, x2 = c.x - a.x, y2 = c.y - a.y;
    const xx = (x1 * v2 - x2 * v1) / det, xy = (y1 * v2 - y2 * v1) / det;
    const yx = (u1 * x2 - u2 * x1) / det, yy = (u1 * y2 - u2 * y1) / det;
    ctx.save();
    ctx.beginPath();
    const centerX = (a.x + b.x + c.x) / 3, centerY = (a.y + b.y + c.y) / 3;
    for (const { x, y } of [a, b, c]) {
      const radius = Math.max(1, Math.hypot(x - centerX, y - centerY));
      ctx.lineTo(x + .6 * (x - centerX) / radius, y + .6 * (y - centerY) / radius);
    }
    ctx.closePath();
    ctx.clip();
    ctx.transform(xx, xy, yx, yy, a.x - xx * a.sourceX - yx * a.sourceY,
      a.y - xy * a.sourceX - yy * a.sourceY);
    ctx.drawImage(image, 0, 0);
    ctx.restore();
  }

  function create(image, pins) {
    const width = image.naturalWidth, height = image.naturalHeight;
    if (!width || !height || pins.length < 2 || !pins.every(pin => Number.isFinite(pin.x) && Number.isFinite(pin.y))) {
      throw new Error('A puppet requires a loaded image and at least two pins in image pixels.');
    }

    const longest = Math.max(width, height);
    const cols = Math.max(4, Math.round(16 * width / longest));
    const rows = Math.max(4, Math.round(16 * height / longest));
    const vertices = [], triangles = [];
    for (let row = 0; row <= rows; row++) {
      for (let col = 0; col <= cols; col++) {
        const u = col / cols, v = row / rows;
        const sourceX = u * width, sourceY = v * height;
        const weights = pins.map(pin => Math.pow(1 + 144 * ((sourceX - pin.x) ** 2 +
          (sourceY - pin.y) ** 2) / longest ** 2, -1.5));
        const total = weights.reduce((sum, weight) => sum + weight, 0);
        vertices.push({ u, v, sourceX, sourceY, weights: weights.map(weight => weight / total), x: 0, y: 0 });
      }
    }
    for (let row = 0; row < rows; row++) {
      for (let col = 0; col < cols; col++) {
        const top = row * (cols + 1) + col, bottom = top + cols + 1;
        triangles.push(...[top, top + 1, bottom + 1, top, bottom + 1, bottom].map(index => vertices[index]));
      }
    }
    const mesh = new Float32Array(triangles.length * 4);
    for (let i = 0; i < triangles.length; i++) {
      mesh[i * 4 + 2] = triangles[i].u;
      mesh[i * 4 + 3] = triangles[i].v;
    }

    function draw(ctx, moves, x, y, scale) {
      const transforms = pins.map(({ x, y }, i) => {
        const { dx = 0, dy = 0, rot = 0, s = 1 } = moves[i] ?? {};
        return { x, y, dx, dy, cos: Math.cos(rot) * s, sin: Math.sin(rot) * s };
      });
      for (const vertex of vertices) {
        let movedX = 0, movedY = 0;
        for (let i = 0; i < transforms.length; i++) {
          const pin = transforms[i], weight = vertex.weights[i];
          const localX = vertex.sourceX - pin.x, localY = vertex.sourceY - pin.y;
          movedX += weight * (pin.x + pin.cos * localX - pin.sin * localY + pin.dx);
          movedY += weight * (pin.y + pin.sin * localX + pin.cos * localY + pin.dy);
        }
        vertex.x = x + movedX * scale;
        vertex.y = y + movedY * scale;
      }

      const { width, height } = ctx.canvas;
      for (let i = 0; i < triangles.length; i++) {
        mesh[i * 4] = triangles[i].x / width * 2 - 1;
        mesh[i * 4 + 1] = 1 - triangles[i].y / height * 2;
      }
      if (drawMesh === undefined) drawMesh = meshRenderer();
      ctx.save();
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      if (!drawMesh?.(ctx, image, mesh)) {
        for (let i = 0; i < triangles.length; i += 3) {
          drawTriangle(ctx, image, triangles[i], triangles[i + 1], triangles[i + 2]);
        }
      }
      ctx.restore();
    }
    return { draw };
  }

  window.Puppet = { create };
})();
