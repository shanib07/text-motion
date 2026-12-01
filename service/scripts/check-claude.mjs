import { CLAUDE_MODEL, configuredClaudeProvider } from '../claude.mjs';

try {
  await configuredClaudeProvider(process.env.MOTION_PROVIDER ?? 'claude').checkAccess();
  console.log(`Claude API access verified for ${CLAUDE_MODEL}.`);
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
