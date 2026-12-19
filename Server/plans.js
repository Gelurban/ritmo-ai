import { validWeight } from './pace.js';

// Only known provider codes can enter the sample database. Names and prices
// do not establish a weekly capacity, so ratios come from the owner.
const plans = {
  claude: { pro: 'Pro', max: 'Max', team: 'Team', enterprise: 'Enterprise' },
  codex: {
    free: 'Free', go: 'Go', plus: 'Plus', pro: 'Pro', prolite: 'Pro Lite', promax: 'Pro Max',
    team: 'Team', business: 'Business', enterprise: 'Enterprise', edu: 'Edu',
    edu_plus: 'Edu Plus', edu_pro: 'Edu Pro', sci: 'Sci', sci_plus: 'Sci Plus',
    self_serve_business_prolite: 'Business Pro Lite', self_serve_business_usage_based: 'Business Usage Based',
    ent26: 'Ent26', hc_consumption: 'HC Consumption', law: 'Law', finserv: 'Finserv',
    enterprise_cbp_automation: 'Enterprise CBP Automation', enterprise_cbp_usage_based: 'Enterprise CBP Usage Based',
  },
};

export function planCode(provider, value) {
  const code = typeof value === 'string' ? value.trim().toLowerCase() : '';
  return Object.hasOwn(plans, provider) && Object.hasOwn(plans[provider], code) ? code : null;
}

export function checkPlanWeights(mapping) {
  const record = value => value && typeof value === 'object' && !Array.isArray(value);
  if (!record(mapping) || !Object.entries(mapping).every(([provider, weights]) =>
    Object.hasOwn(plans, provider) && record(weights) && Object.entries(weights).every(([key, weight]) =>
      planCode(provider, key) === key && validWeight(weight)))) throw new Error('Invalid plan weights');
}

export function accountDetails(config, account, code, override) {
  const { provider } = account;
  const key = planCode(provider, code);
  const plan = key ? plans[provider][key] : undefined;
  const preset = account.weight ?? (key ? config.planWeights?.[provider]?.[key] : undefined);
  const weight = override ?? preset;
  const weightSource = override != null ? 'manual' : account.weight != null ? 'config'
    : preset != null ? 'plan' : undefined;
  return { plan, weight, weightSource, defaultWeight: preset };
}
