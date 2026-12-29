const out = document.getElementById('out');
fetch('/api/status')
  .then((r) => r.json())
  .then((data) => { out.textContent = JSON.stringify(data, null, 2); })
  .catch(() => { out.textContent = 'API unreachable'; });
