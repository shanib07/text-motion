const maxModelBytes = 4 * 1024 * 1024;
// Some generated programs use a width alone to mean a bevel on all edges.
// Skip quoted strings and comments so only an actual pipe call is changed.
const widthOnlyBevel = /"[^"\r\n]*"|'[^'\r\n]*'|#[^\r\n]*|(\|\s*bevel\s*\()\s*(\+?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?)\s*\)/g;
const materialTokens = /"(?:\\.|[^"\\\r\n])*"|'(?:\\.|[^'\\\r\n])*'|#[^\r\n]*|\|\s*mat\s*\(|[()]|\bmetalness(?=\s*=)/g;

function normalizeFormaProgram(source) {
  let materialDepth = 0;
  return source.replace(widthOnlyBevel, (match, call, width) => {
    return call ? call + '"all", ' + width + ')' : match;
  }).replace(materialTokens, token => {
    if (token.startsWith('|')) materialDepth = 1;
    else if (materialDepth > 0 && token === '(') materialDepth++;
    else if (materialDepth > 0 && token === ')') materialDepth--;
    // Three.js calls this metalness. Forma-Pipe accepts metallic.
    else if (materialDepth === 1 && token === 'metalness') return 'metallic';
    return token;
  });
}

// Forma 0.4.1's WASM ABI, shared by the Node and WebKit workers.
export async function buildFormaGlb(program, wasm) {
  const source = program.trim();
  const encoder = new TextEncoder();
  const input = encoder.encode(source);
  if (!input.length || input.length > 16 * 1024) {
    throw new Error('Use a Forma program between 1 byte and 16 KiB.');
  }
  const corrected = normalizeFormaProgram(source);
  const programBytes = corrected === source ? input : encoder.encode(corrected);
  const { instance } = await WebAssembly.instantiate(wasm, {});
  const api = instance.exports;
  const decoder = new TextDecoder();
  const readResult = limit => {
    const size = api.forma_result_len();
    if (size > limit) throw new Error('The Forma result is too large. Simplify the mesh.');
    const bytes = new Uint8Array(api.memory.buffer, api.forma_result_ptr(), size);
    if (api.forma_result_is_err()) throw new Error(decoder.decode(bytes));
    return bytes;
  };

  const session = api.forma_session_new();
  const pointer = api.forma_alloc(programBytes.length);
  new Uint8Array(api.memory.buffer, pointer, programBytes.length).set(programBytes);
  api.forma_session_eval(session, pointer, programBytes.length, 0, 1);
  api.forma_dealloc(pointer, programBytes.length);
  const result = JSON.parse(decoder.decode(readResult(256 * 1024)));
  if (!result.ok) throw new Error(result.text || 'Forma could not build the mesh.');

  const format = api.forma_alloc(3);
  new Uint8Array(api.memory.buffer, format, 3).set([0x67, 0x6c, 0x62]);
  api.forma_session_export(session, format, 3, format, 0, 0);
  const glb = readResult(maxModelBytes).slice();
  api.forma_dealloc(format, 3);
  api.forma_session_free(session);

  if (glb.length < 20) throw new Error('Forma returned an empty GLB.');
  const header = new DataView(glb.buffer);
  if (header.getUint32(0, true) !== 0x46546c67 || header.getUint32(4, true) !== 2 ||
      header.getUint32(8, true) !== glb.length) {
    throw new Error('Forma returned an invalid GLB.');
  }
  return glb;
}
