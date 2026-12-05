// Compile the director's compact vector drawings and layer cues if the detailed layout call fails.
import { exactCopySlots } from './motion.mjs';

const layer = (id, kind, pose, color, options) => ({
  id, kind, pose, color, points: [], mask: 'none', asset: -1, part: -1, ...options,
});
const action = (layer, kind, span, delta = [0, 0, 1, 0]) => ({ layer, kind, span, delta });
const noteFor = {
  draw: 'Trace the line along its path.', enter: 'Bring the layers into position in sequence.',
  travel: 'Carry the subject across the frame.', pulse: 'Accent the beat, then settle.',
  gesture: 'Move the active pin while the base stays planted.', reveal: 'Bring up the lettering word by word.',
};

export function composeOutline(direction, assets, exactCopy) {
  const { outline, style, assetRoles } = direction;
  const [background, ink, accent] = direction.palette;
  const count = Math.max(outline.length, exactCopySlots(exactCopy).length);
  const duration = direction.durationSeconds * 1000;
  const closer = Math.max(1400, Math.round(duration * .22));
  const ending = assets.filter(asset => assetRoles[asset.index] === 'ending');
  const featured = assets.filter(asset => assetRoles[asset.index] === 'feature');
  const shots = Array.from({ length: count }, (_, i) => {
    const beat = outline[Math.round(i * (outline.length - 1) / (count - 1))];
    const last = i === count - 1;
    const x = last ? .5 : { left: .43, right: .57, stack: .5, center: .5 }[beat.layout];
    const y = beat.layout === 'stack' ? .43 : .49;
    const assetsHere = last ? ending : featured.length ? [featured[i % featured.length]] : [];
    const hasCard = assetsHere.length > 0 || style === 'product';
    const layers = [], actions = [];
    const addMove = (id, move, j) => {
      const span = [j * .055, .52 + j * .055];
      switch (move) {
        case 'pulse': actions.push(action(id, move, span, [0, 0, 1.15, 0])); break;
        case 'travel': actions.push(action(id, move, span, [x < .5 ? .08 : -.08, -.025, 1.06, 0])); break;
        case 'enter': actions.push(action(id, move, span, [x < .5 ? -.07 : .07, .04, .9, -4])); break;
        case 'gesture': actions.push(action(id, move, span, [.18, -.14, 1, 0])); break;
        case 'draw': actions.push(action(id, move, span)); break;
      }
    };
    beat.art.forEach((part, j) => {
      const id = j === 0 && !hasCard ? 'hero' : 'art-' + (j + 1);
      const outline = part.paint.endsWith('-line');
      const color = part.paint.startsWith('accent') ? accent : part.paint === 'paper' ? background : ink;
      const box = part.box?.length ? part.box : hasCard ? [x, .69, .57, .15] : [x, y, .84, .46];
      const pose = [...box, 0, 1, 0, 0, .023];
      const finish = { 'accent-glow': 'lit', 'accent-gradient': 'gradient' }[part.paint];
      layers.push(layer(id, outline ? 'outline' : 'vector', pose, color, {
        d: part.d, ...(finish && { finish, colors: [accent, '#ffffff'] }),
      }));
      addMove(id, part.move === 'draw' && !outline ? 'enter' : part.move, j);
    });
    if (hasCard) {
      const slots = Math.max(1, assetsHere.length);
      for (let j = 0; j < slots; j++) {
        const item = assetsHere[j];
        const puppet = style === 'illustration' && item?.alpha && beat.move === 'gesture';
        const kind = style === 'product' ? 'panel' : puppet ? 'puppet' : 'image';
        const width = slots === 1 ? .7 : .82 / slots;
        const cx = slots === 1 ? x : .09 + (j + .5) * width;
        const id = j === 0 ? 'hero' : 'asset-' + j;
        layers.push(layer(id, kind, [cx, y, width, .34, 0, 1, .08, kind === 'panel' && !last ? 12 - i : 0, .06], ink, {
          asset: item?.index ?? -1, mask: kind === 'panel' ? 'round' : 'none',
          points: puppet ? [[.76,.32],[.49,.3],[.31,.93],[.69,.93]] : [],
        }));
        const move = puppet ? 'gesture' : { trace: 'enter', gather: 'enter', glide: 'travel', gesture: 'pulse' }[beat.move] ?? beat.move;
        addMove(id, move, j);
      }
    }
    const focalType = beat.typeTreatment === 'display' || beat.typeTreatment === 'soft-mask';
    const finish = focalType && beat.typeTreatment === 'soft-mask' ? 'soft-mask'
      : beat.typeTreatment === 'letters' ? 'letters' : 'solid';
    const typeY = beat.layout === 'stack' || last ? .8 : .18;
    layers.push(layer('copy','text',[.5, typeY, .88, focalType ? .25 : .2, 0,1,0,0,0], ink,
      { finish, maxTypePx: focalType ? 280 : 0 }));
    actions.push(action('copy','reveal',finish === 'soft-mask' ? [.08, .72] : [.06,.48]));
    const motion = [...new Set(actions.filter(cue => cue.kind !== 'reveal' || beat.copy || exactCopy)
      .map(cue => noteFor[cue.kind]))].join(' ') || 'Hold the composition as the camera settles.';
    return {
      endMs: last ? duration : Math.round((i + 1) * (duration - closer) / (count - 1)),
      copy: beat.copy || (last ? direction.ending : ''), focal: beat.focal, background, layers, actions,
      typeStyle: direction.typeStyle, motion,
      camera: last ? [0,0,1,0] : [0,0,1 + .06 * (1 - i / (count - 1)),style === 'product' ? -9 * (1 - i / (count - 1)) : 0],
      transition: { kind: 'match', layer: 'hero', toLayer: 'hero', ms: 240, note: 'Follow the focal object into the next composition.' },
    };
  });
  return { shots };
}
