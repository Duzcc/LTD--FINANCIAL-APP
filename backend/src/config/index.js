if (process.env.NODE_ENV !== 'test') require('dotenv').config();
process.env.TZ = process.env.TZ || 'Asia/Ho_Chi_Minh';

const env = process.env.NODE_ENV || 'development';
const trimSlash = (value) => (value || '').replace(/\/+$/, '');

const config = {
  env,
  isProduction: env === 'production',
  port: Number(process.env.PORT) || 3000,
  mongoUri: process.env.MONGODB_URI || 'mongodb://127.0.0.1:27017/finance_app',
  mongoDb: process.env.MONGODB_DB || '',
  jwtSecret: process.env.JWT_SECRET || (env === 'production' ? '' : 'dev-only-secret-change-me'),
  jwtExpiresIn: process.env.JWT_EXPIRES_IN || '15m',
  refreshDays: Number(process.env.REFRESH_TOKEN_DAYS) || 30,
  corsOrigins: (process.env.CORS_ORIGINS || '*')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean),
  publicUrl: trimSlash(process.env.PUBLIC_URL),
  paymentRequestDays: Number(process.env.PAYMENT_REQUEST_DAYS) || 7,
  resetTokenMinutes: Number(process.env.RESET_TOKEN_MINUTES || process.env.RESET_CODE_MINUTES) || 15,
  emailVerifyMinutes: Number(process.env.EMAIL_VERIFY_MINUTES) || 1440,
  maxFailedLogins: Number(process.env.MAX_FAILED_LOGINS) || 5,
  lockMinutes: Number(process.env.LOGIN_LOCK_MINUTES) || 0.5,
  rateLimits: {
    auth: Number(process.env.AUTH_RATE_LIMIT) || 50,
    authWindowMs: Number(process.env.AUTH_RATE_WINDOW_MS) || 30 * 1000,
    ai: Number(process.env.AI_RATE_LIMIT) || 30,
    webhook: Number(process.env.WEBHOOK_RATE_LIMIT) || 120,
  },
  ai: {
    provider: (process.env.AI_PROVIDER || '').toLowerCase(),
    apiKey: process.env.AI_API_KEY || process.env.ANTHROPIC_API_KEY || '',
    model: process.env.AI_MODEL || '',
    baseUrl: process.env.AI_BASE_URL || '',
    maxTokens: Number(process.env.AI_MAX_TOKENS) || 800,
  },
  aiService: {
    url: trimSlash(process.env.AI_SERVICE_URL),
    key: process.env.AI_SERVICE_KEY || '',
    timeoutMs: Number(process.env.AI_SERVICE_TIMEOUT_MS) || 30000,
  },
  sepay: {
    apiToken: process.env.SEPAY_API_TOKEN || '',
    apiUrl: trimSlash(process.env.SEPAY_API_URL || 'https://my.sepay.vn/userapi'),
    pollSeconds: Math.max(5, Number(process.env.SEPAY_POLL_SECONDS) || 15),
    ownerEmail: (process.env.SEPAY_OWNER_EMAIL || '').trim().toLowerCase(),
    minGapMs: 3000,
  },
  smtp: {
    host: process.env.SMTP_HOST || '',
    port: Number(process.env.SMTP_PORT) || 587,
    secure: process.env.SMTP_SECURE === 'true',
    user: process.env.SMTP_USER || '',
    pass: process.env.SMTP_PASS || '',
    from: process.env.MAIL_FROM || 'Quản lý chi tiêu <no-reply@finance.local>',
    brevoKey: process.env.BREVO_API_KEY || '',
  },
};

if (!config.mongoDb) {
  const dbInUri = (config.mongoUri.split('?')[0].match(/^mongodb(?:\+srv)?:\/\/[^/]+\/(.*)$/) || [])[1];
  config.mongoDb = dbInUri || 'finance_app';
}

if (config.isProduction && Buffer.byteLength(config.jwtSecret, 'utf8') < 32) {
  throw new Error('JWT_SECRET cần ít nhất 32 byte khi NODE_ENV=production');
}

module.exports = config;
