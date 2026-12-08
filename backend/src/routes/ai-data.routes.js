// AI service gọi ngược lại để lấy đúng phần dữ liệu một công cụ cần, không qua phiên đăng nhập của người dùng
const router = require('express').Router();
const config = require('../config');
const data = require('../services/ai-data.service');
const asyncHandler = require('../middleware/async-handler');
const { unauthorized } = require('../utils/errors');
const { aiDataLimiter } = require('../middleware/rate-limit');

router.use(
  asyncHandler(async (req, _res, next) => {
    if (config.aiService.key && req.get('x-api-key') !== config.aiService.key) throw unauthorized();
    const [scheme, token] = String(req.headers.authorization || '').split(' ');
    if (scheme !== 'Bearer' || !token) throw unauthorized();
    req.user = await data.userFromToken(token);
    next();
  }),
  aiDataLimiter,
);
router.post(
  '/transactions',
  asyncHandler(async (req, res) => res.json(await data.transactions(req.user, req.body))),
);
router.post(
  '/totals',
  asyncHandler(async (req, res) => res.json(await data.totals(req.user, req.body))),
);
router.post(
  '/span',
  asyncHandler(async (req, res) => res.json(await data.span(req.user))),
);

module.exports = router;
