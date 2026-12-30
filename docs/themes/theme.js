const notice = document.querySelector('#notice');
let timer;
function announce(message) {
  notice.textContent = message;
  clearTimeout(timer);
  timer = setTimeout(() => { notice.textContent = ''; }, 2300);
}
document.querySelectorAll('[data-copy]').forEach(button => {
  button.addEventListener('click', async () => {
    const value = button.dataset.copy;
    try {
      await navigator.clipboard.writeText(value);
      announce('Copied ' + value);
    } catch {
      window.prompt('Copy this value', value);
    }
  });
});

const motion = document.querySelector('#motion');
if (motion) {
  const shot = document.querySelector('#shot');
  const still = shot.src;
  const promptLine = document.querySelector('#prompt');
  motion.hidden = false;
  function play(enabled) {
    shot.parentElement.classList.toggle('playing', enabled);
    promptLine.hidden = !enabled;
    shot.src = enabled ? motion.dataset.src : still;
    motion.textContent = enabled ? 'Stop animation' : 'Play animation';
  }
  motion.addEventListener('click', () => play(promptLine.hidden));
  shot.addEventListener('error', () => {
    if (shot.src !== still) {
      play(false);
      announce('Animation unavailable. Showing the still preview.');
    }
  });
}
