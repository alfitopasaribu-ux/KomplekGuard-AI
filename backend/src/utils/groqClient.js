const axios = require('axios');
const groqConfig = require('../config/groq');

// Image and text requests have independent timeouts and model selection.
// No credentials or provider error bodies are returned to the client.
const callGroq = async (systemPrompt, userMessage, { image } = {}) => {
  const model = image
    ? process.env.GROQ_VISION_MODEL || 'qwen/qwen3.8-27b'
    : groqConfig.model;
  const content = image ? [
    { type: 'text', text: userMessage },
    { type: 'image_url', image_url: { url: image } },
  ] : userMessage;
  const response = await axios.post(groqConfig.baseUrl, {
    model,
    messages: [
      { role: 'system', content: systemPrompt },
      { role: 'user', content },
    ],
    response_format: { type: 'json_object' },
    max_completion_tokens: image ? 1200 : 2200,
    temperature: 0,
    ...(model.startsWith('openai/gpt-oss-') ? { reasoning_effort: 'low' } : {}),
    ...(model === 'qwen/qwen3.8-27b' ? { reasoning_effort: 'none' } : {}),
  }, {
    headers: { Authorization: 'Bearer ' + groqConfig.apiKey, 'Content-Type': 'application/json' },
    timeout: image ? 12000 : 14500,
    signal: AbortSignal.timeout(image ? 12500 : 15000),
    maxRedirects: 0,
  });
  return response.data.choices[0].message.content;
};

module.exports = { callGroq };
