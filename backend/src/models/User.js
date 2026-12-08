const { Schema, model } = require('mongoose');

const userSchema = new Schema(
  {
    name: { type: String, required: true, trim: true, minlength: 2, maxlength: 50 },
    email: { type: String, required: true, unique: true, lowercase: true, trim: true, maxlength: 254 },
    passwordHash: { type: String, required: true },
    tokenVersion: { type: Number, default: 0 },
    currency: { type: String, default: 'VND' },
    hideBalance: { type: Boolean, default: false },
    // cho phép gửi số liệu chi tiêu tới mô hình AI bên ngoài (Gemini)
    aiDataSharing: { type: Boolean, default: true },
    resetTokenHash: { type: String, default: null },
    resetTokenExpires: { type: Date, default: null },
    emailVerified: { type: Boolean, default: false },
    emailVerifyTokenHash: { type: String, default: null },
    emailVerifyTokenExpires: { type: Date, default: null },
    failedLogins: { type: Number, default: 0 },
    lockUntil: { type: Date, default: null },
    rates: { type: Map, of: Number, default: undefined },
  },
  { timestamps: true },
);
userSchema.set('toJSON', {
  versionKey: false,
  transform: (_d, r) => ({
    id: String(r._id),
    name: r.name,
    email: r.email,
    currency: r.currency,
    hideBalance: r.hideBalance,
    aiDataSharing: r.aiDataSharing !== false,
    emailVerified: r.emailVerified === true,
    rates: r.rates instanceof Map ? Object.fromEntries(r.rates) : r.rates || undefined,
  }),
});
module.exports = model('User', userSchema);
