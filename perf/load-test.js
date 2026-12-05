import http from 'k6/http';
import { check } from 'k6';

const budgets = JSON.parse(open(__ENV.PERF_BUDGETS || './budgets.json'));
const baseUrl = __ENV.BASE_URL || 'http://127.0.0.1:8090';
const routeNames = Object.keys(budgets.routes);

const requests = {
  discover: [
    '/api/v1/stores/discover?q=coffee&lat=25.0478&lng=121.517&radiusMeters=2000',
    '/api/v1/stores/discover?category=retail.supermarket&lat=25.0478&lng=121.517&radiusMeters=2000',
    '/api/v1/stores/discover?q=coffee&area=Taipei',
  ],
  detail: ['/api/v1/stores/sample-cafe-1'],
  health: ['/api/v1/health'],
};

const thresholds = {
  'http_req_failed{scenario:load}': [`rate<${budgets.maxErrorRate}`],
  'checks{scenario:load}': [`rate>${1 - budgets.maxErrorRate}`],
  dropped_iterations: ['count==0'],
};
for (const name of routeNames) {
  const ceilings = budgets.routes[name];
  thresholds[`http_req_duration{scenario:load,name:${name}}`] = ['p50', 'p95', 'p99'].map(
    (stat) => `p(${stat.slice(1)})<${ceilings[stat]}`,
  );
}

export const options = {
  scenarios: {
    warmup: {
      executor: 'constant-arrival-rate',
      rate: 20,
      timeUnit: '1s',
      duration: budgets.load.warmup,
      preAllocatedVUs: 10,
      maxVUs: 50,
      tags: { phase: 'warmup' },
    },
    load: {
      executor: 'constant-arrival-rate',
      rate: budgets.load.rate,
      timeUnit: '1s',
      duration: budgets.load.duration,
      startTime: budgets.load.warmup,
      preAllocatedVUs: 50,
      maxVUs: 200,
    },
  },
  thresholds,
  summaryTrendStats: ['p(50)', 'p(95)', 'p(99)', 'max', 'count'],
};

function pickRoute() {
  let roll = Math.random();
  for (const name of routeNames) {
    roll -= budgets.load.mix[name];
    if (roll < 0) return name;
  }
  return routeNames[routeNames.length - 1];
}

export default function () {
  const name = pickRoute();
  const paths = requests[name];
  const res = http.get(baseUrl + paths[Math.floor(Math.random() * paths.length)], { tags: { name } });
  const body = res.status === 200 ? safeJson(res.body) : null;
  check(res, {
    'status is 200': (r) => r.status === 200,
    'body is JSON': () => body !== null,
    ...(name === 'discover' && {
      'discover returns items': () => body !== null && Array.isArray(body.items) && body.items.length > 0,
    }),
  });
}

function safeJson(text) {
  try {
    return JSON.parse(text);
  } catch {
    return null;
  }
}

export function handleSummary(data) {
  const metric = (key) => data.metrics[key];
  const routes = {};
  for (const name of routeNames) {
    const values = metric(`http_req_duration{scenario:load,name:${name}}`).values;
    routes[name] = {
      count: values.count,
      p50: round(values['p(50)']),
      p95: round(values['p(95)']),
      p99: round(values['p(99)']),
      max: round(values.max),
    };
  }
  const thresholdsPassed = Object.values(data.metrics).every((m) =>
    Object.values(m.thresholds || {}).every((t) => t.ok),
  );
  const results = {
    schema: 1,
    commit: __ENV.PERF_COMMIT || 'unknown',
    measuredAt: new Date().toISOString(),
    environment: __ENV.PERF_ENV || 'unknown',
    provider: 'sample',
    load: { rate: budgets.load.rate, duration: budgets.load.duration },
    routes,
    errorRate: metric('http_req_failed{scenario:load}').values.rate,
    droppedIterations: metric('dropped_iterations') ? metric('dropped_iterations').values.count : 0,
    thresholdsPassed,
  };

  const out = { stdout: table(results) };
  if (__ENV.PERF_RESULTS) out[__ENV.PERF_RESULTS] = JSON.stringify(results, null, 2) + '\n';
  return out;
}

function table(results) {
  const pad = (value, width) => String(value).padStart(width);
  const lines = [
    '',
    `load ${results.load.rate} req/s for ${results.load.duration}, ${results.environment}`,
    `${'route'.padEnd(10)}${pad('count', 7)}${pad('p50 ms', 20)}${pad('p95 ms', 20)}${pad('p99 ms', 20)}${pad('max ms', 9)}`,
  ];
  for (const [name, r] of Object.entries(results.routes)) {
    const ceilings = budgets.routes[name];
    const cell = (stat) => {
      const mark = r[stat] < ceilings[stat] ? '' : ' FAIL';
      return pad(`${r[stat]} / ${ceilings[stat]}${mark}`, 20);
    };
    lines.push(`${name.padEnd(10)}${pad(r.count, 7)}${cell('p50')}${cell('p95')}${cell('p99')}${pad(r.max, 9)}`);
  }
  lines.push(
    `error rate ${results.errorRate} (max ${budgets.maxErrorRate}), dropped iterations ${results.droppedIterations}`,
    `thresholds ${results.thresholdsPassed ? 'passed' : 'BREACHED'}`,
    '',
  );
  return lines.join('\n');
}

function round(ms) {
  return Math.round(ms * 100) / 100;
}
