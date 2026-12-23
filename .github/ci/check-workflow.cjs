// Static event-transition audit; Node built-ins only. Does not call GitHub or run tests.
// Run: node .github/ci/check-workflow.cjs
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const root = path.resolve(__dirname, '../..');
const workflows = path.join(root, '.github/workflows');
const files = fs.readdirSync(workflows).filter(f => /\.ya?ml$/.test(f));
assert.deepEqual(files.sort(), ['build.yml', 'windows-installer.yml'], 'Audit new workflows explicitly when adding them');
const installer = fs.readFileSync(path.join(workflows, 'windows-installer.yml'), 'utf8').replace(/\r\n/g, '\n');
assert.match(installer, /permissions:\n  contents: read/);
assert.doesNotMatch(installer, /^\s*(pull_request_target|contents: write)/m);
assert.match(installer, /smoke:\n[^\n]*\n    needs: build\n    runs-on: windows-2025/);
const text = fs.readFileSync(path.join(workflows, 'build.yml'), 'utf8').replace(/\r\n/g, '\n');
const isAnime = text.startsWith('name: AnimeFlix CI\n');
const jobBlocks = [...text.slice(text.indexOf('\njobs:\n')).matchAll(/^  ([\w-]+):\n([\s\S]*?)(?=^  [\w-]+:\n|$(?![\s\S]))/gm)];
assert.equal(jobBlocks.length, isAnime ? 5 : 2);
const jobs = new Map(jobBlocks.map(([, id, body]) => [id, body]));
const types = text.match(/^    types: \[([^\]]+)\]$/m)[1].split(',').map(s => s.trim());
assert.deepEqual([...types].sort(), ['opened','synchronize','reopened','ready_for_review','converted_to_draft'].sort());
assert.match(text, /push:\n    branches: \[main\]/);
assert.match(text, /pull_request:\n    branches: \[main\]/);
assert.doesNotMatch(text, /^\s*(paths|paths-ignore|pull_request_target|schedule):/m);
assert.match(text, /permissions:\n  contents: read/);
assert.doesNotMatch(text, /^\s+(actions|checks|pull-requests|contents): write/m);
assert.match(text, /group: \$\{\{ github.workflow \}\}-\$\{\{ github.event.pull_request.number \|\| github.run_id \}\}/);
assert.match(text, /cancel-in-progress: \$\{\{ github.event_name == 'pull_request' \}\}/);
assert.doesNotMatch(text, /\bref:\s*\$\{\{\s*github\.event\.pull_request\.head\.ref/);
assert.match(text, /CI_HEAD_SHA: \$\{\{ github.event.pull_request.head.sha \|\| github.sha \}\}/);
assert.match(text, /CI_BASE_SHA: \$\{\{ github.event.pull_request.base.sha \}\}/);
assert.match(text, /CI_TESTED_SHA: \$\{\{ github.sha \}\}/);

// Evaluate the actual checked-in, actionlint-validated expressions with fixture contexts.
function evaluate(expression, github, os = '') {
  const code = expression.trim().replace(/^\$\{\{\s*/, '').replace(/\s*\}\}$/, '');
  return vm.runInNewContext(code, {github, matrix: {os}, format: (s, ...v) => s.replace(/\{(\d+)\}/g, (_, i) => v[+i])}, {timeout: 100});
}
function context(event, action, draft, head = 'a'.repeat(40), base = 'b'.repeat(40), run = 1) {
  return {event_name: event, run_id: run, workflow: 'CI', sha: 'c'.repeat(40), event: {action,
    pull_request: event === 'pull_request' ? {draft, number: 17, head: {sha: head}, base: {sha: base}} : {}}};
}
function audit(github) {
  const draft = github.event_name === 'pull_request' && github.event.pull_request.draft;
  const active = [], names = [];
  for (const [id, body] of jobs) {
    const gate = body.match(/^    if: (.+)$/m)[1];
    const name = body.match(/^    name: (.+)$/m)[1];
    if (evaluate(gate, github)) {
      active.push(id);
      for (const os of /matrix:\n        os: \[/.test(body) ? ['ubuntu-24.04','windows-latest'] : ['']) names.push(name.startsWith('${{') ? evaluate(name, github, os) : name);
    } else if (id !== 'fast') {
      assert.match(evaluate(name, github), /^Deferred \(draft\) - /, 'Skipped Full jobs must not use Full validation names');
    }
  }
  const expected = isAnime ? ['episodes','duckdns-offline','regression','ui-regression'] : ['windows'];
  assert.deepEqual(active, draft ? ['fast'] : expected);
  assert.deepEqual(names, draft ? ['Fast CI'] : isAnime ? [
    'Episode system (ubuntu-24.04)', 'Episode system (windows-latest)',
    'DuckDNS offline (ubuntu-24.04)', 'DuckDNS offline (windows-latest)',
    'AnimeFlix regression checks', 'AnimeCP, DMV and alias regression checks'] : ['windows']);
  const title = evaluate(text.match(/^run-name: (.+?) - \$\{\{ github.event.pull_request.head.sha/m)[1], github);
  assert.equal(title, draft ? 'Fast CI (draft)' : 'Full CI');
}
let cases = 0;
for (const action of ['opened','synchronize','reopened']) for (const draft of [true, false]) { audit(context('pull_request', action, draft)); cases++; }
// Model every transition, including the second Ready event at the same head SHA.
const transitions = [
  ['opened',true,'a'], ['synchronize',true,'d'], ['ready_for_review',false,'d'],
  ['synchronize',false,'e'], ['converted_to_draft',true,'e'],
  ['ready_for_review',false,'e'], ['converted_to_draft',true,'e'],
  ['synchronize',true,'f'], ['ready_for_review',false,'f'], ['reopened',false,'g'],
];
let previousRun = 0;
for (const [action,draft,letter] of transitions) {
  const github = context('pull_request',action,draft,letter.repeat(40),'b'.repeat(40),++previousRun);
  audit(github);
  assert.equal(evaluate('github.event.pull_request.number || github.run_id',github),17, 'Every readiness cycle must reuse the PR concurrency group');
  assert.equal(evaluate('github.event.pull_request.head.sha || github.sha',github),letter.repeat(40), 'Readiness must identify the current event head, not an earlier Full run');
  assert.equal(evaluate('github.sha',github),'c'.repeat(40), 'Checkout stays pinned to the event merge commit');
  cases++;
}
for (const event of ['push','workflow_dispatch']) { audit(context(event,'',false)); cases++; }
if (isAnime) {
  const duck = jobs.get('duckdns-offline');
  assert(duck.indexOf('id: caddy-cache') < duck.indexOf('uses: actions/setup-go@v7'));
  assert.match(duck, /uses: actions\/setup-go@v7\n        if: steps.caddy-cache.outputs.cache-hit != 'true'/);
  assert.match(duck, /Build pinned Caddy and DNS module for offline validation\n        if: steps.caddy-cache.outputs.cache-hit != 'true'/);
  assert.match(duck, /run: python app_code\/tools\/animeflix_toolset\/check_duckdns.py/);
  for (const hit of [true,false]) {
    const code = "steps['caddy-cache'].outputs['cache-hit'] != 'true'";
    const cold = vm.runInNewContext(code,{steps:{'caddy-cache':{outputs:{'cache-hit':String(hit)}}}});
    assert.equal(cold,!hit, 'Only cache misses install Go and rebuild; offline tests remain unconditional');
  }
}
console.log(`PASS ${cases} event/transition cases; Full names, concurrency, SHA identity, permissions${isAnime ? ' and Caddy cache paths' : ''}`);
