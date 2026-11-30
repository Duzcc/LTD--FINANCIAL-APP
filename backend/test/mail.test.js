process.env.NODE_ENV = 'test';
process.env.SMTP_HOST = 'smtp.test';
process.env.SMTP_USER = 'test-user';
process.env.SMTP_PASS = 'test-password';
process.env.BREVO_API_KEY = '';

const { test } = require('node:test');
const assert = require('node:assert/strict');
const nodemailer = require('nodemailer');

const messages = [];
nodemailer.createTransport = () => ({
  sendMail: async (message) => messages.push(message),
});

const { sendResetLink, sendVerificationLink } = require('../src/services/mail.service');

test('email xác minh và đặt lại mật khẩu mở thẳng ứng dụng', async () => {
  const verificationLink = 'http://10.0.2.2:3000/api/auth/open-app/verify-email?token=verify-token';
  await sendVerificationLink('an@example.com', 'An', verificationLink);

  const verificationEmail = messages.shift();
  assert.ok(verificationEmail.html.includes(`href="${verificationLink}"`));
  assert.ok(verificationEmail.text.includes(verificationLink));

  const resetLink = 'http://10.0.2.2:3000/api/auth/open-app/reset-password?token=reset-token';
  await sendResetLink('an@example.com', 'An', resetLink);

  const resetEmail = messages.shift();
  assert.ok(resetEmail.html.includes(`href="${resetLink}"`));
  assert.ok(resetEmail.text.includes(resetLink));

  for (const email of [verificationEmail, resetEmail]) {
    assert.equal((email.html.match(/<a\b/g) || []).length, 1);
    assert.doesNotMatch(`${email.html}\n${email.text}`, /tiếp tục trên trình duyệt|Mở ứng dụng/i);
  }
});
