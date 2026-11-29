const status = document.querySelector('#status');

try {
  const response = await fetch('./image.wasm');
  if (!response.ok) throw new Error(`HTTP ${response.status} loading image.wasm`);
  const bytes = await response.arrayBuffer();
  const { instance } = await WebAssembly.instantiate(bytes);
  const width = instance.exports.image_width();
  const height = instance.exports.image_height();
  // const frameTime = document.querySelector('#frame-time');
  function generateFrame() {
    const start = performance.now();
    const pointer = instance.exports.image_pixels();
    const elapsed = performance.now() - start;
    // frameTime.value = `${elapsed.toFixed(2)} ms`;
    return pointer;
  }
  const canvas = document.querySelector('#image');
  canvas.width = width;
  canvas.height = height;
  const context = canvas.getContext('2d');
  let image;
  function drawFrame() {
    const pointer = generateFrame();
    const buffer = instance.exports.memory.buffer;
    if (!image || image.data.buffer !== buffer) {
      const pixels = new Uint8ClampedArray(buffer, pointer, width * height * 4);
      image = new ImageData(pixels, width, height);
    }
    context.putImageData(image, 0, 0);
  }
  drawFrame();
  status.textContent = '';
  const codes = ['KeyW', 'KeyS', 'KeyD', 'KeyA', 'KeyE', 'KeyQ',
    'ArrowRight', 'ArrowLeft', 'ArrowUp', 'ArrowDown', 'KeyC', 'KeyZ', 'KeyR'];
  let keys = 0;
  let previous;
  let pending = false;
  function frame(time) {
    pending = false;
    if (!keys) return;
    instance.exports.camera_step(keys, (time - previous) / 1000);
    previous = time;
    drawFrame();
    schedule();
  }
  function schedule() {
    if (!pending) {
      pending = true;
      requestAnimationFrame(frame);
    }
  }
  window.addEventListener('keydown', event => {
    const index = codes.indexOf(event.code);
    if (index < 0 || event.ctrlKey || event.metaKey || event.altKey) return;
    event.preventDefault();
    if (!keys) previous = performance.now();
    keys |= 1 << index;
    schedule();
  });
  window.addEventListener('keyup', event => {
    const index = codes.indexOf(event.code);
    if (index >= 0) keys &= ~(1 << index);
  });
  window.addEventListener('blur', () => { keys = 0; });
} catch (error) {
  status.textContent = `Failed to render image: ${error.message}`;
  console.error(error);
}
