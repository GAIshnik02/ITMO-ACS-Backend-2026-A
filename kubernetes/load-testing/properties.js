import http from 'k6/http';
import { check, fail } from 'k6';
import { Counter, Trend } from 'k6/metrics';

const baseUrl = (__ENV.BASE_URL || '').replace(/\/$/, '');
const rate = Number(__ENV.RATE || 120);
if (!baseUrl || !Number.isInteger(rate) || rate < 4) {
  throw new Error('Set BASE_URL and an integer RATE >= 4');
}

const requests = new Counter('load_requests');
const errors = new Counter('load_errors');
const latency = new Trend('response_time_ms');

const routes = [
  { name: 'list', path: '/api/v1/properties?page=0&size=20' },
  { name: 'filter', path: '/api/v1/properties/filter?page=0&size=20' },
];

export const options = {
  insecureSkipTLSVerify: __ENV.INSECURE_TLS === 'true',
  discardResponseBodies: true,
  scenarios: {
    properties: {
      executor: 'ramping-arrival-rate',
      startRate: 4,
      timeUnit: '1s',
      preAllocatedVUs: Math.min(rate, 40),
      maxVUs: Math.max(rate, 40),
      stages: [
        { duration: '30s', target: Math.ceil(rate / 4) },
        { duration: '30s', target: Math.ceil(rate / 2) },
        { duration: '30s', target: rate },
        { duration: '3m', target: rate },
        { duration: '30s', target: 4 },
      ],
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.01'],
    http_req_duration: ['p(95)<1000'],
    checks: ['rate>0.99'],
    dropped_iterations: ['count==0'],
  },
};

export function setup() {
  for (const route of routes) {
    const response = http.get(`${baseUrl}${route.path}`, { timeout: '10s' });
    if (response.status !== 200) {
      fail(`Preflight ${route.name}: HTTP ${response.status}`);
    }
  }
}

export default function () {
  const route = routes[Math.random() < 0.5 ? 0 : 1];
  const tags = { route: route.name };
  const response = http.get(`${baseUrl}${route.path}`, {
    tags: { name: route.name, ...tags },
    timeout: '5s',
  });
  const ok = check(response, { 'HTTP 200': (r) => r.status === 200 }, tags);
  requests.add(1, tags);
  errors.add(ok ? 0 : 1, tags);
  latency.add(response.timings.duration, tags);
}
