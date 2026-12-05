import { exactCopySlots } from './motion.mjs';

const palettes = [
  ['#101324','#e9e8ff','#9c8bff','#312d5c'],
  ['#101b1a','#eafcf6','#83e6b5','#2c534a'],
  ['#221512','#fff0d5','#ffa970','#632f38'],
];

function visual(id, kind, pose, color, { asset = -1, points = [], mask = 'round', part = -1, d = '' } = {}) {
  return { id, kind, pose, color, asset, points, mask, part, d };
}

export const sampleMotion = {
  async chooseMotion({ brief, assets, revisionNotes, previousPlan }) {
    const request = [brief, revisionNotes].filter(Boolean).join(' ');
    const product = /screenshot|walkthrough|demo|interface|dashboard|\bui\b|2[.]5d/iu.test(request);
    const art = /character|puppet|illustrat|mascot|hand.drawn/iu.test(request) ||
      (!product && assets.some(asset => asset.alpha));
    const style = art ? 'illustration' : product ? 'product' : previousPlan?.direction.style ?? 'kinetic';
    const seconds = Number(request.match(/\b(\d+)\s*(?:seconds?|secs?|s)\b/iu)?.[1] ?? previousPlan?.direction.durationSeconds ?? 10);
    return {
      style, typeStyle: 'editorial', palette: palettes[0].slice(0, 3),
      outline: ['A mark appears','The fold opens','Pieces assemble','The mark settles','Closing title'].map((focal, i) => ({
        focal, copy: focal, move: ['trace','glide','gather','pulse','settle'][i], layout: ['stack','left','right','stack','center'][i],
        art: [{d: 'M4 68 Q30 12 50 45 T96 32', paint: 'ink-line', move: i ? 'hold' : 'draw'},
          {d: 'M40 45 L60 35 L55 55 Z', paint: 'accent', move: i % 2 ? 'pulse' : 'enter'}],
      })),
      reason: art ? 'Layered artwork lets the character and its surroundings move independently.' :
        product ? 'Perspective cards give the product a clear place to be discovered.' :
          'Typography and shape changes give the short message a clear rhythm.',
      treatment: 'Start with one focal point, carry it through the middle, and give the ending room.',
      ending: 'Hold the last line in the center.',
      durationSeconds: Math.min(20, Math.max(8, seconds)),
      poseBased: art,
      assetRoles: assets.map(() => 'feature'),
      requiredAsset: !assets.length && /use (?:the |my )?(?:exact|real) (?:product screenshot|logo)/iu.test(request)
        ? 'the exact screenshot or logo requested in your brief' : '',
    };
  },

  async planMotion({ brief, exactCopy, direction, assets, revisionNotes }) {
    const slots = exactCopySlots(exactCopy);
    const lines = ['Meet your next idea.', 'Open the possibilities.', 'Find your focus.', 'Make it yours.', 'Make it clear.'];
    const count = Math.max(5, slots.length);
    const seconds = direction.durationSeconds;
    const closer = revisionNotes ? Math.min(3, seconds * .29) : seconds * .25;
    const assetsForArt = assets.find(asset => asset.alpha) ?? assets[0];
    const variant = Array.from(brief).reduce((sum, letter) => sum + letter.codePointAt(0), 0) % palettes.length;
    const [dark, ink, accent, muted] = palettes[variant];
    const expressive = /speed|fast|bold|brisk|punchy/iu.test(brief);
    return { shots: Array.from({ length: count }, (_, i) => {
      const last = i === count - 1;
      const x = last ? .5 : [.45,.57,.43,.54][i % 4];
      const y = last ? .49 : [.51,.57,.56,.48][i % 4];
      const layers = [
        visual('back', 'shape', [.5,.64,1.02,.57,0,.5,0,0,.45], muted, { mask: 'circle' }),
      ];
      if (!last && direction.style === 'product') {
        layers.push(visual('hero', 'panel', [x,y,.66,.48,0,1,.12,i % 2 ? 14 : -12,.08], accent,
          { asset: assets.length ? i % assets.length : -1 }));
      } else if (!last && direction.style === 'illustration' && assetsForArt) {
        layers.push(visual('hero', assetsForArt.alpha ? 'puppet' : 'image', [x,y,.68,.49,0,1,0,0,.1], accent,
          { asset: assetsForArt.index, points: assetsForArt.alpha ? [[.78,.34],[.49,.29],[.3,.92],[.7,.92]] : [] }));
      } else if (assets.length && direction.style === 'kinetic') {
        layers.push(visual('hero', 'image', [x,y,.58,.32,0,1,0,0,0], ink, { asset: i % assets.length, mask: 'none' }));
      } else {
        const angular = expressive && !last;
        layers.push(visual('hero', angular ? 'path' : 'shape',
          [x,last ? .63 : y,angular ? .61 : .43,last ? .036 : .23,variant * 9 + i * 11,1,0,0,.36], accent,
          { mask: i % 2 && !last ? 'circle' : 'round', points: angular ? [[.02,.78],[.62,.09],[.94,.27],[.51,.56],[.74,.57],[.24,.94]] : [] }));
      }
      if (!last) layers.push(visual('orbit', 'vector', [1 - x,.73,.2,.1,i * 20,1,0,0,0], ink,
        { d: 'M48 0 Q53 41 100 48 Q60 55 50 100 Q40 60 0 50 Q40 42 48 0 Z' }));
      layers.push(visual('copy', 'text', [.5,last ? .47 : .205,.84,.18,0,1,0,0,0], ink));
      return {
        typeStyle: direction.style === 'product' ? 'mono' : expressive ? 'heavy' : 'editorial',
        actions: last ? [] : [{
          layer: 'hero', kind: layers[1].kind === 'puppet' ? 'gesture' : expressive ? 'pulse' : 'enter',
          span: [.04, expressive ? .65 : .51],
          delta: layers[1].kind === 'puppet' ? [.21,-.16,1,0] : expressive ? [.02,0,1.26,12] : [.07,.035,.87,-5],
        }],
        endMs: last ? seconds * 1000 : Math.round((i + 1) * (seconds - closer) * 1000 / (count - 1)),
        copy: slots.length ? '' : lines[i % lines.length],
        background: dark,
        focal: last ? 'Centered end card' : direction.style === 'product' ? 'Featured product panel' :
          direction.style === 'illustration' ? 'Illustration and supporting details' : 'Headline and changing accent',
        motion: last ? 'Settle into the closing line.' : 'Move the focus with the supporting graphic.',
        transition: { kind: i === count - 2 || direction.style === 'kinetic' ? 'morph' : 'match',
          layer: 'hero', toLayer: 'hero', ms: Math.min(420, Math.floor((seconds - closer) * 1000 / (count - 1)) - 360), note: 'Carry the main object into the next composition.' },
        camera: last ? [0,0,1,0] : [.04 * i,0,1 - .025 * i,-13 + i * 6],
        layers,
      };
    }) };
  },

  async choreographMotion({ plan }) {
    return {
      tracks: plan.beats.slice(0, -1).flatMap(beat => beat.layers.filter(layer =>
        ['hero', 'orbit'].includes(layer.id)).map(layer => ({
        shot: beat.number, layer: layer.id,
        keys: layer.kind === 'panel'
          ? [[0,0,0,1,0,1,0,0],[.28,.018,.026,1.07,5,1,0,0],[1,0,0,1,0,1,0,0]]
          : [[0,0,.026,1,0,1,0,0],[.28,.026,-.04,layer.id === 'hero' && layer.kind === 'path' ? 1.34 : 1.13,13,1,.35,-.24],
            [.74,-.017,.02,.98,-8,1,-.17,.14],[1,0,0,1,0,1,0,0]],
      }))),
      events: plan.beats.map(beat => ({ name: `focus.${beat.number}`, ms: beat.stillAtMs })),
    };
  },
};
