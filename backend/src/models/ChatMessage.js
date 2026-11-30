const { Schema, model } = require('mongoose');
const { ownedPlugin } = require('./plugin');

const chatMessageSchema = new Schema({
  role: { type: String, required: true, enum: ['user', 'assistant'] },
  text: { type: String, default: '', maxlength: 4000 },
  tools: { type: [String], default: [] },
  actions: { type: [Schema.Types.Mixed], default: [] },
});
chatMessageSchema.plugin(ownedPlugin);
module.exports = model('ChatMessage', chatMessageSchema);
