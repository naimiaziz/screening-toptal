// CloudFront Function (viewer-request) attached to the SPA (S3) behaviour only.
// Angular uses HTML5 routing: /article/foo must be served by /index.html.
// Requests for real files (anything with an extension) pass through untouched.
function handler(event) {
  var request = event.request;
  var uri = request.uri;

  if (uri.indexOf('.') === -1) {
    request.uri = '/index.html';
  }
  return request;
}
