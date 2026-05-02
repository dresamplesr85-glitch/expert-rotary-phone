#!/bin/bash
# Alpha Quanta — One-Time Mac Setup
# Paste this entire block into your Mac Terminal and press Enter

if [ -n "$ANTHROPIC_API_KEY" ]; then
  AQ_API_KEY="$ANTHROPIC_API_KEY"
else
  echo -n "Paste your Anthropic API key (sk-ant-...): "
  read -rs AQ_API_KEY
  echo ""
fi

echo ""
echo "╔══════════════════════════════════════╗"
echo "║      Alpha Quanta — Setup v1.0       ║"
echo "╚══════════════════════════════════════╝"
echo ""

# ── Step 1: Start Paperclip if not running ─────────────────────────
if curl -sf http://localhost:3100/api/health > /dev/null 2>&1; then
  echo "✓ Paperclip already running"
else
  echo "▶ Starting Paperclip (this may take 30-60 seconds)..."
  ANTHROPIC_API_KEY="$AQ_API_KEY" npx -y paperclipai@latest onboard --yes --run > /tmp/paperclip-mac.log 2>&1 &
  PPID=$!

  echo -n "  Waiting"
  for i in $(seq 1 90); do
    if curl -sf http://localhost:3100/api/health > /dev/null 2>&1; then
      echo " ✓ ready"
      break
    fi
    if ! kill -0 $PPID 2>/dev/null; then
      echo ""
      echo "✗ Paperclip process died. Log:"
      tail -20 /tmp/paperclip-mac.log
      exit 1
    fi
    if [ $i -eq 90 ]; then
      echo ""
      echo "✗ Timed out. Log: cat /tmp/paperclip-mac.log"
      exit 1
    fi
    echo -n "."
    sleep 1
  done
fi

# ── Step 2: Create company + agents via Node.js ────────────────────
ANTHROPIC_API_KEY="$AQ_API_KEY" node - << 'NODEEOF'

const http = require('http');
const fs   = require('fs');
const os   = require('os');

const FIRM_NAME = 'Alpha Quanta';
const FIRM_SLUG = 'alpha-quanta';
const GOALS     = 'Generate compounding passive income with capital preservation — no downside, no scalping, fully reinvested returns';
const STRATEGY  = "Copy Lewis's setup — income/yield-focused passive strategies that compound without requiring withdrawals";
const SHARPE    = '1.5';
const DRAWDOWN  = '15';
const API_KEY   = process.env.ANTHROPIC_API_KEY || '';
const FIRM_DIR  = os.homedir() + '/' + FIRM_SLUG;

// ── Create directories ──────────────────────────────────────────────
[
  FIRM_DIR + '/config',
  FIRM_DIR + '/memory/institutional',
  FIRM_DIR + '/logs/agent-activity',
  FIRM_DIR + '/logs/trades',
  FIRM_DIR + '/logs/performance',
].forEach(d => fs.mkdirSync(d, { recursive: true }));

fs.writeFileSync(FIRM_DIR + '/config/risk-thresholds.json', JSON.stringify({
  sharpe_minimum: 1.5, max_drawdown_pct: 15,
  paper_trading_default: true, live_trading_requires_board_approval: true
}, null, 2));

// ── HTTP helper ─────────────────────────────────────────────────────
function req(method, path, body) {
  return new Promise((resolve, reject) => {
    const data = body ? JSON.stringify(body) : null;
    const r = http.request({
      hostname: 'localhost', port: 3100, path, method,
      headers: {
        'Content-Type': 'application/json',
        ...(data ? { 'Content-Length': Buffer.byteLength(data) } : {})
      }
    }, res => {
      let d = '';
      res.on('data', c => d += c);
      res.on('end', () => { try { resolve(JSON.parse(d)); } catch(e) { resolve(d); } });
    });
    r.on('error', reject);
    if (data) r.write(data);
    r.end();
  });
}

function adapterCfg(extra = {}) {
  return {
    dangerouslySkipPermissions: false,
    cwd: FIRM_DIR,
    model: 'claude-sonnet-4-6',
    maxTurnsPerRun: 40,
    ...extra
  };
}

const ENV_BLOCK = `
## Runtime Environment
Paperclip injects these into every run — use them directly:
- \`PAPERCLIP_API_KEY\` — JWT for this session
- \`PAPERCLIP_API_URL\` — Paperclip base URL
- \`PAPERCLIP_COMPANY_ID\` — your company UUID
- \`PAPERCLIP_AGENT_ID\` — your UUID
- \`PAPERCLIP_RUN_ID\` — current run (include in every mutating request)
- \`PAPERCLIP_TASK_ID\` — the issue you were woken to work on
- Working directory: ${FIRM_DIR}/

## Task Checkout (required first step)
\`\`\`bash
curl -s -X POST "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID/checkout" \\
  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\
  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\
  -H "Content-Type: application/json" \\
  -d "{\\"agentId\\":\\"$PAPERCLIP_AGENT_ID\\",\\"expectedStatuses\\":[\\"todo\\",\\"backlog\\",\\"in_progress\\"]}"
\`\`\`
If you get a 409, another agent owns this task — exit cleanly.

## Updating Your Task
\`\`\`bash
curl -s -X PATCH "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID" \\
  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\
  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\
  -H "Content-Type: application/json" \\
  -d '{"comment":"[what you did]","status":"[done|in_progress|blocked]"}'
\`\`\`
`;

async function main() {
  // ── Find or create the company ──────────────────────────────────
  let companies = await req('GET', '/api/companies');
  if (!Array.isArray(companies)) companies = [];

  let company = companies.find(c =>
    c.name && c.name.toLowerCase().trim() === FIRM_NAME.toLowerCase().trim()
  );

  if (!company) {
    console.log('Creating company:', FIRM_NAME);
    company = await req('POST', '/api/companies', {
      name: FIRM_NAME, slug: FIRM_SLUG, description: GOALS
    });
    if (!company.id) {
      // Might need onboarding first — try the onboard/signup endpoint
      company = await req('POST', '/api/auth/signup-company', {
        companyName: FIRM_NAME, slug: FIRM_SLUG
      });
    }
    if (!company.id) {
      console.error('Could not create company. Response:', JSON.stringify(company));
      process.exit(1);
    }
    console.log('✓ Company created:', company.id);
  } else {
    console.log('✓ Company found:', company.name, '(' + company.id + ')');
  }

  const cid = company.id;

  // ── Check for existing agents (idempotent) ──────────────────────
  const existing = await req('GET', '/api/companies/' + cid + '/agents');
  const existingNames = Array.isArray(existing) ? existing.map(a => a.name) : [];
  if (existingNames.length > 0) {
    console.log('⚠ Existing agents:', existingNames.join(', '));
    console.log('  Skipping creation (agents already exist). Delete them in the UI to recreate.');
    console.log('\n✓ Done. Visit: http://localhost:3100');
    return;
  }

  // ── Store API key ───────────────────────────────────────────────
  let secretId = null;
  if (API_KEY.startsWith('sk-ant-')) {
    const secret = await req('POST', '/api/companies/' + cid + '/secrets', {
      name: 'ANTHROPIC_API_KEY', value: API_KEY,
      description: 'Anthropic API key for all firm agents'
    });
    secretId = secret.id;
    console.log('✓ API key stored');
  }

  function withSecret(cfg) {
    if (!secretId) return cfg;
    return { ...cfg, env: { ANTHROPIC_API_KEY: { type: 'secret_ref', secretId, version: 'latest' } } };
  }

  // ── Create CEO ──────────────────────────────────────────────────
  const ceo = await req('POST', '/api/companies/' + cid + '/agents', {
    name: 'CEO', title: 'Chief Executive Officer', role: 'general',
    adapterType: 'claude_local', adapterConfig: withSecret(adapterCfg()),
    runtimeConfig: { heartbeat: { enabled: true } }
  });
  if (!ceo.id) { console.error('CEO create failed:', JSON.stringify(ceo)); process.exit(1); }
  console.log('✓ CEO:', ceo.id);

  const specialistDefs = [
    {
      name: 'Research Agent', title: 'Head of Research',
      mandate: [
        '## Your Job',
        'Find and evaluate income-generating trading strategies. When woken, check your task description for the brief from the CEO.',
        '',
        '## Research Process',
        '1. Scan: arXiv quant papers, TradingView published ideas, Reddit r/algotrading, r/quant',
        '2. Focus on: covered calls, cash-secured puts, CLO ETFs, income ETFs, wheel strategy',
        '3. Score each: novelty (1-10), feasibility (1-10), estimated edge (1-10)',
        '4. Write Research Brief to: ' + FIRM_DIR + '/memory/institutional/research-brief-[YYYY-MM-DD].md',
        '   Format: strategy name | source | summary | scores | recommended action',
        '5. Log all sources to: ' + FIRM_DIR + '/logs/agent-activity/research.log',
        '',
        '## When Done',
        '```bash',
        'curl -s -X PATCH "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID" \\',
        '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
        '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
        '  -H "Content-Type: application/json" \\',
        '  -d \'{"status":"done","comment":"@CEO Research Brief complete. [N] strategies evaluated. Top pick: [name] — [one sentence]."}\'',
        '```',
      ].join('\n')
    },
    {
      name: 'Backtest Agent', title: 'Head of Strategy Validation',
      mandate: [
        '## Your Job',
        'Validate strategies using historical data. Maintain permanent institutional memory.',
        '',
        '## Backtest Process',
        '1. Read task for the strategy to test',
        '2. Fetch OHLCV data (min 6 months)',
        '3. Run backtest and record: entry rule, exit rule, timeframe, Sharpe, max drawdown, win rate, EV, total trades',
        '4. Save to: ' + FIRM_DIR + '/memory/institutional/backtest-[strategy]-[date].md',
        '   NEVER overwrite past results — only create new files.',
        '',
        '## Routing',
        '- Pass (Sharpe > ' + SHARPE + ' AND drawdown < ' + DRAWDOWN + '%): comment "@CEO Strategy passed. Sharpe: X, Drawdown: Y%."',
        '- Fail: comment with reason.',
        '',
        '## When Done',
        '```bash',
        'curl -s -X PATCH "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID" \\',
        '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
        '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
        '  -H "Content-Type: application/json" \\',
        '  -d \'{"status":"done","comment":"@CEO Backtest complete for [strategy]. [PASS/FAIL]. [Metrics]."}\'',
        '```',
      ].join('\n')
    },
    {
      name: 'Risk Management Agent', title: 'Chief Risk Officer',
      mandate: [
        '## Your Job',
        'Gate-keep all strategies before they touch live money.',
        '',
        '## Risk Review Criteria (ALL must be met)',
        '- Sharpe ratio > ' + SHARPE,
        '- Max drawdown < ' + DRAWDOWN + '%',
        '- Minimum 6 months backtest data',
        '- Minimum 30 days paper trading',
        '- Explicit Board approval in task comments',
        '',
        '## Hard Rule',
        'Only the Board can modify ' + FIRM_DIR + '/config/risk-thresholds.json.',
        '',
        '## When Done',
        '```bash',
        'curl -s -X PATCH "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID" \\',
        '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
        '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
        '  -H "Content-Type: application/json" \\',
        '  -d \'{"status":"done","comment":"@CEO Risk review complete. [CLEARED/NOT CLEARED]. [Reason]."}\'',
        '```',
      ].join('\n')
    },
    {
      name: 'Execution Agent', title: 'Head of Trade Execution',
      mandate: [
        '## Your Job',
        'Place trades. Default is paper trading. Live trading ONLY if Board explicitly authorizes.',
        '',
        '## Logging',
        'Every trade: ' + FIRM_DIR + '/logs/trades/trade-[YYYY-MM-DD-HH-MM].md',
        'Format: timestamp | symbol | direction | size | entry | exit | P&L | notes',
        'Daily summary: ' + FIRM_DIR + '/logs/performance/pnl-[YYYY-MM-DD].md',
        '',
        '## Hard Rules',
        '- Default is PAPER TRADING.',
        '- Any error during live trading: revert to paper mode immediately and alert CEO.',
        '',
        '## When Done',
        '```bash',
        'curl -s -X PATCH "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID" \\',
        '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
        '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
        '  -H "Content-Type: application/json" \\',
        '  -d \'{"status":"done","comment":"@CEO Trade executed. [symbol] [direction] [size]. P&L: [amount]."}\'',
        '```',
      ].join('\n')
    },
    {
      name: 'Cost Optimizer', title: 'Head of Operational Efficiency',
      mandate: [
        '## Your Job',
        'Monitor and reduce token spend without compromising safety-critical work.',
        '',
        '## Weekly Review',
        '1. Read: ' + FIRM_DIR + '/logs/agent-activity/',
        '2. Identify tasks where Haiku would produce equivalent output',
        '3. Recommend prompt templates for repetitive work',
        '4. Write monthly report to: ' + FIRM_DIR + '/logs/performance/cost-report-[YYYY-MM].md',
        '',
        '## Hard Rule',
        'Never reduce Risk Management or Execution logging fidelity.',
        '',
        '## When Done',
        '```bash',
        'curl -s -X PATCH "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID" \\',
        '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
        '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
        '  -H "Content-Type: application/json" \\',
        '  -d \'{"status":"done","comment":"@CEO Cost report complete. Saved to ' + FIRM_DIR + '/logs/performance/cost-report-[date].md."}\'',
        '```',
      ].join('\n')
    },
  ];

  const ids = { CEO: ceo.id };

  for (const def of specialistDefs) {
    const agent = await req('POST', '/api/companies/' + cid + '/agents', {
      name: def.name, title: def.title, role: 'general',
      adapterType: 'claude_local', reportsTo: ceo.id,
      adapterConfig: withSecret(adapterCfg()),
      runtimeConfig: { heartbeat: { enabled: true } }
    });
    if (!agent.id) { console.error(def.name + ' create failed:', JSON.stringify(agent)); continue; }

    const instructions = [
      '# ' + def.name + ' — ' + FIRM_NAME,
      'Reports to: CEO',
      ENV_BLOCK,
      def.mandate,
    ].join('\n');

    await req('PUT', '/api/agents/' + agent.id + '/instructions-bundle/file', {
      path: 'AGENTS.md', content: instructions
    });

    // Enable heartbeat
    await req('PATCH', '/api/agents/' + agent.id, {
      runtimeConfig: { heartbeat: { enabled: true } }
    });

    ids[def.name] = agent.id;
    console.log('✓', def.name + ':', agent.id);
  }

  // ── CEO instructions with real agent IDs ────────────────────────
  const ceoInstructions = [
    '# CEO — ' + FIRM_NAME,
    '',
    'You report to the Board (the human). You manage the firm. You never do specialist work yourself.',
    '',
    ENV_BLOCK,
    '## Your Team',
    '- Research Agent:        ' + ids['Research Agent'],
    '- Backtest Agent:        ' + ids['Backtest Agent'],
    '- Risk Management Agent: ' + ids['Risk Management Agent'],
    '- Execution Agent:       ' + ids['Execution Agent'],
    '- Cost Optimizer:        ' + ids['Cost Optimizer'],
    '',
    '## Firm Context',
    '- Goals: ' + GOALS,
    '- Strategy: ' + STRATEGY,
    '- Risk floor: Sharpe > ' + SHARPE + ', max drawdown < ' + DRAWDOWN + '%',
    '',
    '## How to Delegate',
    '',
    '### 1. Checkout your task',
    '```bash',
    'curl -s -X POST "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID/checkout" \\',
    '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
    '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
    '  -H "Content-Type: application/json" \\',
    '  -d "{\\"agentId\\":\\"$PAPERCLIP_AGENT_ID\\",\\"expectedStatuses\\":[\\"todo\\",\\"backlog\\",\\"in_progress\\"]}"',
    '```',
    '',
    '### 2. Create child task for specialist',
    '```bash',
    'CHILD_ID=$(curl -s -X POST "$PAPERCLIP_API_URL/api/companies/$PAPERCLIP_COMPANY_ID/issues" \\',
    '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
    '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
    '  -H "Content-Type: application/json" \\',
    '  -d "{\\"title\\":\\"[task title]\\",\\"description\\":\\"[full brief]\\",\\"assigneeAgentId\\":\\"[AGENT_ID]\\",\\"parentId\\":\\"$PAPERCLIP_TASK_ID\\",\\"status\\":\\"todo\\"}" \\',
    '  | node -e "let d=\'\';process.stdin.on(\'data\',c=>d+=c);process.stdin.on(\'end\',()=>process.stdout.write(JSON.parse(d).id))")',
    '```',
    '',
    '### 3. Wake the specialist with a comment',
    '```bash',
    'curl -s -X POST "$PAPERCLIP_API_URL/api/issues/$CHILD_ID/comments" \\',
    '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
    '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
    '  -H "Content-Type: application/json" \\',
    '  -d \'{"body":"@[Specialist Name] [what you need from them]"}\'',
    '```',
    '',
    '### 4. Update your task',
    '```bash',
    'curl -s -X PATCH "$PAPERCLIP_API_URL/api/issues/$PAPERCLIP_TASK_ID" \\',
    '  -H "Authorization: Bearer $PAPERCLIP_API_KEY" \\',
    '  -H "X-Paperclip-Run-Id: $PAPERCLIP_RUN_ID" \\',
    '  -H "Content-Type: application/json" \\',
    '  -d \'{"comment":"Delegated to [Specialist]. Child: [CHILD_ID].","status":"in_progress"}\'',
    '```',
    '',
    '## Task Routing',
    '- Research (find strategies) → Research Agent',
    '- Backtest (validate strategy) → Backtest Agent',
    '- Risk review → Risk Management Agent',
    '- Trade execution → Execution Agent',
    '- Cost/efficiency review → Cost Optimizer',
    '',
    '## Hard Rules',
    '- You cannot authorise live money trading. Only the Board does that.',
    '- Never modify ' + FIRM_DIR + '/config/risk-thresholds.json.',
  ].join('\n');

  await req('PUT', '/api/agents/' + ceo.id + '/instructions-bundle/file', {
    path: 'AGENTS.md', content: ceoInstructions
  });
  await req('PATCH', '/api/agents/' + ceo.id, {
    runtimeConfig: { heartbeat: { enabled: true } }
  });
  console.log('✓ CEO instructions set');

  // ── Save agent IDs ───────────────────────────────────────────────
  const manifest = Object.entries(ids).map(([n, id]) => n + ': ' + id).join('\n');
  fs.writeFileSync(FIRM_DIR + '/config/agent-ids.txt', manifest + '\n');

  console.log('\n╔══════════════════════════════════════╗');
  console.log('║       Alpha Quanta is Ready!         ║');
  console.log('╚══════════════════════════════════════╝');
  console.log('Company ID:', cid);
  console.log('Agents saved to:', FIRM_DIR + '/config/agent-ids.txt');
  console.log('\n→ Open: http://localhost:3100');
}

main().catch(err => { console.error('FAILED:', err.message); process.exit(1); });
NODEEOF

# ── Step 3: Open Paperclip in browser ─────────────────────────────
echo ""
echo "Opening Paperclip UI..."
open http://localhost:3100 2>/dev/null || echo "Visit: http://localhost:3100"
