import { HttpInterceptorFn } from '@angular/common/http';

/**
 * Delivery-pipeline patch: the API is served from the same origin as the SPA
 * (CloudFront routes /api/* to the load balancer), so the base URL is relative.
 * In local development `ng serve` proxies /api to the backend (proxy.conf.json).
 */
export const API_BASE = '/api';

export const apiInterceptor: HttpInterceptorFn = (req, next) => {
  const apiReq = req.clone({ url: `${API_BASE}${req.url}` });
  return next(apiReq);
};
