// One JSON line per event: easy to grep and to use as evidence
export const log = (event, fields = {}) =>
  console.log(JSON.stringify({ ts: new Date().toISOString(), svc: process.env.SERVICE_NAME, event, ...fields }));
