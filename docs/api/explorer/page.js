const servers = await (await fetch("/servers.json")).json();

// FeatureGate doesn't answer pages from other origins, so requests go through
// the small server that delivered this page. The curl example keeps the real address.
function throughThisServer(request) {
  const index = servers.findIndex((server) => request.url.startsWith(`${server}/`));
  if (index >= 0) request.url = `${location.origin}/servers/${index}${request.url.slice(servers[index].length)}`;
  return request;
}

window.SwaggerUIBundle({
  url: "/openapi.yaml",
  dom_id: "#explorer",
  tryItOutEnabled: true,
  displayRequestDuration: true,
  showMutatedRequest: false,
  validatorUrl: null,
  requestInterceptor: throughThisServer
});
