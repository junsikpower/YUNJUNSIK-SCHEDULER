function escapeRegex(text) {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

export function filterFor(site) {
  const host = `([a-z0-9-]+\\.)*${escapeRegex(site.host)}\\.?`;
  let origin = `https?://${host}(:[0-9]+)?`;
  if (site.port === 80) {
    origin = `(http://${host}(:80)?|https://${host}:80)`;
  } else if (site.port === 443) {
    origin = `(https://${host}(:443)?|http://${host}:443)`;
  } else if (site.port != null) {
    origin = `https?://${host}:${site.port}`;
  }
  return `^${origin}${escapeRegex(site.path)}([/?#]|$)`;
}

export function makeRule(site, id) {
  return {
    id,
    action: { type: 'redirect', redirect: { extensionPath: '/blocked.html' } },
    condition: {
      regexFilter: filterFor(site),
      isUrlFilterCaseSensitive: true,
      resourceTypes: ['main_frame'],
    },
  };
}
