import { mount } from 'svelte';
import App from './App.svelte';
import { initTheme } from './theme.js';
import './app.css';

// The theme listener starts before the first render: the host may have sent the
// message already, and `theme.js` asks for it again if it did.
initTheme();

mount(App, { target: document.getElementById('app') });
