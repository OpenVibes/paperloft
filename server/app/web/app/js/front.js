// The front page: the same rooftop as the sign-in screen, and whether the server is well.
import { loftScene } from './ui/scene.js';

loftScene(document.getElementById('stage'), { text: 'top' });
const state = document.getElementById('state');
try {
  const s = await (await fetch('/api/v1/health')).json();
  state.textContent = !s.db ? 'The database is not answering.' : s.ollama ? `Running, version ${s.version}` : `Running, version ${s.version}. The language model is not answering, so AI is off.`;
} catch { state.textContent = 'The server is not answering.'; }
