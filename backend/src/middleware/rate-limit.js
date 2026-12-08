const rateLimit = require('express-rate-limit');
const config = require('../config');

const limiter = (limit, windowMs, message, extra = {}) =>
  rateLimit({
    windowMs,
    limit,
    standardHeaders: true,
    legacyHeaders: false,
    message: { error: { code: 'TOO_MANY_REQUESTS', message } },
    ...extra,
  });

const authLimiter = limiter(
  config.rateLimits.auth,
  config.rateLimits.authWindowMs,
  'Bạn thử quá nhiều lần, vui lòng thử lại sau 30 giây.',
);
const aiLimiter = limiter(config.rateLimits.ai, 60 * 1000, 'Bạn thao tác quá nhanh, vui lòng đợi một chút.', {
  keyGenerator: (req) => String(req.user?._id || req.ip),
});

const aiDataLimiter = limiter(config.rateLimits.aiData, 60 * 1000, 'Tra dữ liệu quá nhiều lần.', {
  keyGenerator: (req) => String(req.user._id),
});

module.exports = { authLimiter, aiLimiter, aiDataLimiter };
