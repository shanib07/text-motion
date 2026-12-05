import assert from 'node:assert/strict';
import { createServer } from 'node:http';

const port = Number(process.env.TEXT_MOTION_PLAYGROUND_TEST_PORT ?? 18893);
const brief = 'A five-second product scene showing five finishes.';
const start = '```html\n<!DOCTYPE html><html><head><title>Live Playground fixture</title>';
const end = `<script type="importmap">{"imports":{}}</script></head><body>
<canvas id="c" width="108" height="192"></canvas>
<script>
window.TOTAL = 5;
window.ready = Promise.resolve();
window.renderAt = time => {
  const context = document.querySelector('canvas').getContext('2d');
  context.fillStyle = \`hsl(\${time * 50} 60% 45%)\`;
  context.fillRect(0, 0, 108, 192);
};
</script></body></html>\n\`\`\``;
let previousRequest;

createServer(async (req, res) => {
  assert.equal(req.method, 'POST');
  assert.equal(req.url, '/chat/completions');
  assert.equal(req.headers.authorization, 'Bearer sk-text-motion-ui-fixture');
  assert.equal(req.headers.accept, 'text/event-stream');
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const request = Buffer.concat(chunks).toString('utf8');
  const body = JSON.parse(request);
  assert.equal(body.model, 'moonshotai/kimi-k3.1-pro');
  assert.equal(body.stream, true);
  assert.equal(body.max_tokens, 16384);
  assert.equal(body.seed, 0);
  assert.equal(body.reasoning_effort, 'low');
  assert.match(body.messages[0].content, /Decide the ending/);
  const inputs = JSON.parse(body.messages[1].content[0].text);

  if (inputs.brief === 'Playground fixture outage') {
    return res.writeHead(503, { 'Content-Type': 'application/json', 'x-request-id': 'playground-outage' })
      .end('{"error":{"code":"fixture_service_unavailable"}}');
  }

  res.writeHead(200, { 'Content-Type': 'text/event-stream', 'x-request-id': 'playground-stream' });
  const event = value => res.write(`data: ${JSON.stringify(value)}\r\n\r\n`);
  const delta = (content, finishReason = null) => event({ choices: [{ delta: { content }, finish_reason: finishReason }] });
  event({ choices: [{ delta: { reasoning_content: 'Fixture provider field' } }] });
  delta(start);
  if (inputs.brief.includes('partial')) return res.end();

  assert.equal(inputs.brief, brief);
  if (previousRequest !== undefined) {
    assert.equal(request, previousRequest);
    console.log('Generate Video and Playground sent identical Kimi payloads.');
  }
  previousRequest = request;
  setTimeout(() => {
    delta(end, 'stop');
    event({ choices: [], usage: { completion_tokens: 86 } });
    res.end('data: [DONE]\r\n\r\n');
  }, 10_000);
}).listen(port, '127.0.0.1', () => console.log(`Playground fixture on ${port}`));
