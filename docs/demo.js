"use strict";

(() => {
  const canvas = document.querySelector(".selection canvas");
  const ctx = canvas.getContext("2d");
  const { width, height } = canvas;
  const fuji = document.getElementById("fuji");
  const undo = document.getElementById("undo");
  const sticker = document.getElementById("sticker");
  const toast = document.querySelector(".toast");
  let marks = [], stroke, timer;

  function notify(message) {
    clearTimeout(timer);
    toast.textContent = message;
    timer = setTimeout(() => { toast.textContent = ""; }, 2400);
  }

  function arrowhead(x, y, angle) {
    ctx.save();
    ctx.translate(x, y);
    ctx.rotate(angle);
    ctx.moveTo(-31, -14);
    ctx.lineTo(0, 0);
    ctx.lineTo(-31, 14);
    ctx.restore();
  }

  function paint({ tool, color, points, number }) {
    const [x, y] = points[0];
    const [u, v] = points.at(-1);
    ctx.beginPath();
    ctx.strokeStyle = ctx.fillStyle = color;
    ctx.lineWidth = 7;
    ctx.lineJoin = ctx.lineCap = "round";
    switch (tool) {
      case "label":
        ctx.font = 'bold 45px "PingFang SC", sans-serif';
        ctx.fillText("富士山", 842, 79);
        ctx.moveTo(818, 59);
        ctx.quadraticCurveTo(762, 52, 700, 108);
        arrowhead(700, 108, Math.atan2(56, -62));
        break;
      case "box":
        ctx.rect(x, y, u - x, v - y);
        break;
      case "circle":
        ctx.ellipse((x + u) / 2, (y + v) / 2, Math.abs(u - x) / 2, Math.abs(v - y) / 2, 0, 0, 2 * Math.PI);
        break;
      case "arrow":
        ctx.moveTo(x, y);
        ctx.lineTo(u, v);
        arrowhead(u, v, Math.atan2(v - y, u - x));
        break;
      case "pen":
        for (const point of points) ctx.lineTo(...point);
        break;
      case "number":
        ctx.arc(u, v, 29, 0, 2 * Math.PI);
        ctx.fill();
        ctx.save();
        ctx.fillStyle = ["#ffffff", "#ffce37", "#40cd87"].includes(color) ? "#25243a" : "white";
        ctx.font = "bold 36px sans-serif";
        ctx.textAlign = "center";
        ctx.textBaseline = "middle";
        ctx.fillText(number, u, v + 2, 45);
        ctx.restore();
        return;
    }
    ctx.stroke();
  }

  function render() {
    ctx.clearRect(0, 0, width, height);
    marks.forEach(paint);
    if (stroke) paint(stroke);
    undo.disabled = !marks.length;
  }

  function reset() {
    marks = [
      { tool: "label", color: "white", points: [[0, 0]] },
      { tool: "circle", color: "white", points: [[43, 104], [231, 292]] }
    ];
    stroke = null;
    sticker.hidden = true;
    document.querySelector('[data-tool="arrow"]').click();
    document.querySelector('.ink[title="白色"]').click();
    render();
  }

  for (const selector of ["[data-tool]", ".ink"]) {
    const buttons = document.querySelectorAll(selector);
    for (const button of buttons) {
      button.onclick = () => {
        for (const other of buttons) other.setAttribute("aria-pressed", other === button);
      };
    }
  }
  undo.onclick = () => { marks.pop(); render(); };
  document.getElementById("reset").onclick = reset;
  reset();

  function position(e) {
    const rect = canvas.getBoundingClientRect();
    return [
      Math.max(0, Math.min(width, (e.clientX - rect.left) * width / rect.width)),
      Math.max(0, Math.min(height, (e.clientY - rect.top) * height / rect.height))
    ];
  }

  function start(point) {
    stroke = {
      tool: document.querySelector('[data-tool][aria-pressed="true"]').dataset.tool,
      color: document.querySelector('.ink[aria-pressed="true"]').style.getPropertyValue("--ink"),
      number: 1 + marks.filter(mark => mark.tool === "number").length, points: [point]
    };
  }

  function finish() {
    const [x, y] = stroke.points[0];
    const [u, v] = stroke.points.at(-1);
    // A short tap adds an example centered near the pointer.
    if (stroke.points.length <= 2 && Math.hypot(u - x, v - y) < 8) {
      const a = Math.max(95, Math.min(width - 95, x));
      const b = Math.max(72, Math.min(height - 72, y));
      if (stroke.tool === "arrow") stroke.points = [[a - 80, b + 50], [a + 80, b - 50]];
      if (stroke.tool === "pen") stroke.points = [[a - 50, b], [a - 15, b + 35], [a + 50, b - 35]];
      if (["box", "circle"].includes(stroke.tool)) stroke.points = [[a - 90, b - 66], [a + 90, b + 66]];
    }
    marks.push(stroke);
    stroke = null;
    render();
  }

  canvas.onpointerdown = e => {
    if (!e.isPrimary || e.button !== 0) return;
    canvas.setPointerCapture(e.pointerId);
    start(position(e));
  };
  canvas.onpointermove = e => {
    if (!stroke || !canvas.hasPointerCapture(e.pointerId)) return;
    if (stroke.tool === "pen") stroke.points.push(position(e));
    else stroke.points[1] = position(e);
    render();
  };
  canvas.onpointerup = e => {
    if (!stroke || !canvas.hasPointerCapture(e.pointerId)) return;
    if (stroke.tool !== "pen") stroke.points[1] = position(e);
    finish();
  };
  canvas.onlostpointercapture = () => { stroke = null; render(); };
  canvas.tabIndex = 0;
  canvas.onkeydown = e => {
    if (e.key === "Enter" && !stroke) {
      start([width / 2, height / 2]);
      finish();
    }
  };

  // The desktop's fixed selection starts at pixel (296, 125) in the source image.
  function snapshot() {
    const output = document.createElement("canvas");
    output.width = width;
    output.height = height;
    const layer = output.getContext("2d");
    layer.drawImage(fuji, 296, 125, width, height, 0, 0, width, height);
    layer.drawImage(canvas, 0, 0);
    return output;
  }

  function updateExportButtons() {
    for (const button of document.querySelectorAll("#save, #copy, #pin")) {
      button.disabled = !fuji.naturalWidth || !fuji.complete;
    }
  }
  fuji.addEventListener("load", updateExportButtons);
  fuji.addEventListener("error", () => notify("示例图加载失败，请刷新页面"));
  updateExportButtons();

  document.getElementById("save").onclick = () => {
    const link = document.createElement("a");
    link.download = "OreoShot-Fuji.png";
    link.href = snapshot().toDataURL();
    link.click();
  };
  document.getElementById("copy").onclick = async () => {
    try {
      const png = new Promise(resolve => snapshot().toBlob(resolve));
      await navigator.clipboard.write([new ClipboardItem({ "image/png": png })]);
      notify("已复制选区");
    } catch {
      notify("无法复制，请用下载按钮保存");
    }
  };

  document.getElementById("pin").onclick = () => {
    sticker.querySelector("img").src = snapshot().toDataURL();
    sticker.style.left = sticker.style.top = sticker.style.width = "";
    sticker.hidden = false;
    notify("拖动中间移位，拖动边缘缩放");
  };
  sticker.querySelector("button").onclick = () => { sticker.hidden = true; };
  document.addEventListener("keydown", e => {
    if (e.key === "Escape" && !document.querySelector("dialog[open]")) sticker.hidden = true;
  });
  let drag;
  const ratio = width / height;
  function place(x, y) {
    const viewport = document.documentElement;
    sticker.style.left = Math.max(0, Math.min(x, viewport.clientWidth - sticker.offsetWidth)) + "px";
    sticker.style.top = Math.max(0, Math.min(y, viewport.clientHeight - sticker.offsetHeight)) + "px";
  }
  function handle(e, rect) {
    const margin = e.pointerType === "touch" ? 18 : 9;
    const x = e.clientX < rect.left + margin ? -1 : e.clientX > rect.right - margin ? 1 : 0;
    const y = e.clientY < rect.top + margin ? -1 : e.clientY > rect.bottom - margin ? 1 : 0;
    return { x, y };
  }
  function clearHint() {
    sticker.style.cursor = "";
    sticker.removeAttribute("data-resize");
  }
  function hover(e) {
    const rect = sticker.getBoundingClientRect();
    const { x, y } = handle(e, rect);
    if (e.target !== sticker || (!x && !y)) return clearHint();
    const direction = !y ? "ew" : !x ? "ns" : x === y ? "nwse" : "nesw";
    sticker.style.cursor = direction + "-resize";
    sticker.dataset.resize = direction;
    sticker.style.setProperty("--x", (e.clientX - rect.left) + "px");
    sticker.style.setProperty("--y", (e.clientY - rect.top) + "px");
  }
  function resize(rect, newWidth, x, y) {
    sticker.style.width = Math.max(132, newWidth) + "px";
    place(rect.left + (rect.width - sticker.offsetWidth) * (1 - x) / 2,
          rect.top + (rect.height - sticker.offsetHeight) * (1 - y) / 2);
  }
  sticker.onpointerdown = e => {
    if (e.target !== sticker || !e.isPrimary || e.button !== 0) return;
    const rect = sticker.getBoundingClientRect();
    drag = { rect, startX: e.clientX, startY: e.clientY, ...handle(e, rect) };
    sticker.removeAttribute("data-resize");
    sticker.setPointerCapture(e.pointerId);
  };
  sticker.onpointermove = e => {
    if (!drag) return hover(e);
    if (!sticker.hasPointerCapture(e.pointerId)) return;
    const { rect, startX, startY, x, y } = drag;
    const dx = e.clientX - startX, dy = e.clientY - startY;
    if (!x && !y) return place(rect.left + dx, rect.top + dy);
    // Project corner drags onto the image diagonal so the aspect ratio stays fixed.
    const delta = (x * dx + y * dy / ratio) / (x * x + y * y / (ratio * ratio));
    resize(rect, rect.width + delta, x, y);
  };
  sticker.onpointerleave = clearHint;
  sticker.onlostpointercapture = () => { drag = null; clearHint(); };
  sticker.onkeydown = e => {
    if (e.metaKey || e.ctrlKey || !["+", "=", "-"].includes(e.key)) return;
    const rect = sticker.getBoundingClientRect();
    resize(rect, rect.width * (e.key === "-" ? 0.8 : 1.25), 0, 0);
  };
  window.addEventListener("resize", () => {
    if (!sticker.hidden) place(sticker.offsetLeft, sticker.offsetTop);
  });
})();
