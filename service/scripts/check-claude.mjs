import { CLAUDE_MODEL, configuredClaudeProvider } from '../claude.mjs';

try {
  const provider = configuredClaudeProvider(process.env.MOTION_PROVIDER ?? 'claude');
  await provider.checkAccess();
  console.log(`Claude API access verified for ${CLAUDE_MODEL}.`);
  const labels = { direction: 'Style selection', storyboard: 'Storyboard', choreography: 'Choreography', review: 'Frame review' };
  for (const [stage, model] of Object.entries(await provider.motionModels())) console.log(`${labels[stage]}: ${model}`);
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
