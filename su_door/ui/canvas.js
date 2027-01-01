'use strict';

// 画布只负责投影和命中测试。成品尺寸、影响范围、开向折线都来自会话。
const DoorCanvas = (() => {
  const get = id => document.getElementById(id);
  const label = { left: '左开', right: '右开', up: '上翻', down: '下翻' };
  const px = value => value + 'px';
  const icon = name => '<svg class="ico" aria-hidden="true"><use href="#i-' + name + '"/></svg>';
  const precision = value => String(Number(value.toFixed(6)));
  const dimension = (value, axis) => axis === 'col' && Number.isInteger(value) ? value.toFixed(1) : precision(value);

  function contained(box, rect) {
    return rect.left >= box.left && rect.top >= box.top && rect.right <= box.right && rect.bottom <= box.bottom;
  }

  function popupPosition(width, height, popup, anchor) {
    const clamp = (n, max) => Math.max(8, Math.min(n, max - 8));
    const reverse = anchor.right + 14 + popup.width > width - 8;
    const midY = (anchor.top + anchor.bottom) / 2;
    const top = clamp(midY - popup.height / 2, height - popup.height);
    const x = reverse ? anchor.left - popup.width - 14 : anchor.right + 14;
    return { reverse, left: clamp(x, width - popup.width), top, tip: clamp(midY - top - 6, popup.height - 12) };
  }

  // 标注拥挤时优先保留当前选中位置，再按实际屏幕间距避让。
  function visibleTicks(centers, gap, priority) {
    const used = new Map();
    const indices = new Set();
    const add = i => {
      const bucket = Math.floor(centers[i] / gap);
      for (const neighbor of [bucket - 1, bucket, bucket + 1]) {
        if (used.has(neighbor) && Math.abs(centers[i] - used.get(neighbor)) < gap) return;
      }
      used.set(bucket, centers[i]);
      indices.add(i);
    };
    priority.forEach(add);
    centers.forEach((_, i) => add(i));
    return indices;
  }

  function cards() {
    return Object.entries(label).map(([key, name]) =>
      '<button data-opening="' + key + '"><i class="hinge ' + key + '"></i>' + name + '</button>'
    ).join('');
  }

  class Preview {
    constructor(submit, setInput) {
      this.submit = submit;
      this.setInput = setInput;
      this.viewport = get('viewport');
      this.sheet = get('sheet');
      this.plan = get('plan');
      this.rulers = get('rulers');
      this.popup = get('settings');
      this.zoom = 1;
      this.nodes = new Map();
      this.selected = [];
      this.popupId = null;
      get('opening-cards').innerHTML = get('batch-menu').innerHTML = cards();
      this.bind();
      new ResizeObserver(() => this.arrange()).observe(get('canvas'));
    }

    render(state, error) {
      const old = this.state;
      this.state = state;
      const { params, layout, selection } = state;
      get('grid-mode').textContent = params.cols + ' 列 × ' + params.rows + ' 行';
      const selectedIds = new Set(selection);
      this.selected = layout?.doors.filter(door => selectedIds.has(door.id)) || [];
      if (!layout) {
        this.plan.replaceChildren();
        this.rulers.replaceChildren();
        this.nodes.clear();
        this.context();
        return;
      }
      const structure = !old?.layout || old.params.cols !== params.cols || old.params.rows !== params.rows;
      if (structure) {
        this.closePopup();
        this.nodes.clear();
        this.plan.replaceChildren();
        this.rulers.replaceChildren();
        this.zoom = 1;
      }
      if (this.popupId && !selectedIds.has(this.popupId)) this.closePopup();
      const fragment = document.createDocumentFragment();
      for (const door of layout.doors) {
        let node = this.nodes.get(door.id);
        if (!node) {
          node = document.createElement('div');
          node.className = 'door';
          node.tabIndex = 0;
          node.setAttribute('role', 'option');
          node.dataset.door = door.id;
          node.innerHTML = '<svg class="mark" preserveAspectRatio="none" aria-hidden="true"><polyline/></svg>' +
            '<span class="tick">' + icon('check') + '</span><button class="pill"></button>';
          this.nodes.set(door.id, node);
          fragment.append(node);
        }
        const selected = selectedIds.has(door.id);
        node.classList.toggle('selected', selected);
        node.setAttribute('aria-selected', String(selected));
        const conflict = error && (error.target === door.id ||
          (['col', 'row'].includes(error.target) && (error.index === undefined || door[error.target] === error.index)));
        node.classList.toggle('conflict', Boolean(conflict));
        if (node.dataset.opening !== door.opening || node.dataset.size !== door.w + '/' + door.h) {
          node.dataset.size = door.w + '/' + door.h;
          node.dataset.opening = door.opening;
          const caption = '第 ' + (door.row + 1) + ' 行 · 第 ' + (door.col + 1) + ' 列 · ' +
            label[door.opening] + ' · ' + dimension(door.w, 'col') + ' × ' + precision(door.h) + ' mm';
          node.setAttribute('aria-label', caption);
          node.querySelector('.mark').setAttribute('viewBox', '0 0 ' + door.w + ' ' + door.h);
          node.querySelector('polyline').setAttribute('points', door.mark.map(point => point.join(',')).join(' '));
        }
      }
      this.plan.append(fragment);
      this.arrange();
    }

    arrange() {
      const layout = this.state?.layout;
      if (!layout) return;
      const { bounds, doors } = layout;
      const w = this.viewport.clientWidth;
      const h = this.viewport.clientHeight;
      if (!w || !h) return;
      const compact = w < 480 || h < 320;
      const margin = compact ? 12 : 28;
      const rulerW = compact ? 108 : 122;
      const rulerH = compact ? 64 : 80;
      const freeW = Math.max(40, w - rulerW - margin * 2);
      const freeH = Math.max(40, h - rulerH - margin * 2);
      const scale = Math.min(freeW / bounds.w, freeH / bounds.h) * this.zoom;
      const width = bounds.w * scale;
      const height = bounds.h * scale;
      const left = rulerW + margin + Math.max(0, (freeW - width) / 2);
      const top = rulerH + margin + Math.max(0, (freeH - height) / 2);
      Object.assign(this.sheet.style, { width: px(Math.ceil(width + rulerW + 2 * margin)),
        height: px(Math.ceil(height + rulerH + 2 * margin)) });
      Object.assign(this.plan.style, { width: px(width), height: px(height), left: px(left), top: px(top) });
      const ticks = { col: [], row: [] };
      for (const door of doors) {
        const node = this.nodes.get(door.id);
        const x = (door.x - bounds.x) * scale;
        const y = (bounds.y + bounds.h - door.y - door.h) * scale;
        const dw = door.w * scale;
        const dh = door.h * scale;
        Object.assign(node.style, { left: px(x), top: px(y), width: px(dw), height: px(dh) });
        const tiny = dw < 32 || dh < 32;
        const small = dw < 100 || dh < 64;
        node.classList.toggle('compact', small);
        node.classList.toggle('tiny', tiny);
        if (tiny) node.title = node.getAttribute('aria-label');
        else node.removeAttribute('title');
        const pill = node.querySelector('.pill');
        const content = small ? '<i class="hinge ' + door.opening + '"></i>' : label[door.opening] + icon('down');
        if (pill.dataset.content !== content) {
          pill.dataset.content = content;
          pill.innerHTML = content;
          pill.setAttribute('aria-label', label[door.opening] + '，打开门扇设置');
        }
        if (door.row === 0) ticks.col.push({ start: left + x, size: dw });
        if (door.col === 0) ticks.row.push({ start: top + y, size: dh });
      }
      this.renderRulers(ticks, left, top);
      get('scale').textContent = Math.round(this.zoom * 100) + '%';
      get('zoom-in').disabled = this.zoom >= 6;
      get('zoom-out').disabled = this.zoom <= 0.25;
      this.context();
      this.refreshPopup();
      this.highlight(document.activeElement.dataset.key);
    }

    renderRulers(ticks, left, top) {
      const layout = this.state.layout;
      if (!this.rulers.childElementCount) {
        this.rulers.innerHTML = '<button id="select-all" title="全选格子" aria-label="全选格子">' + icon('select') + '</button>' +
          ['row', 'col'].map(axis => ticks[axis].map((_, i) => {
            const field = '第 ' + (i + 1) + (axis === 'col' ? ' 列' : ' 行');
            return '<div class="rule ' + axis + '"><input inputmode="decimal" data-key="' + axis + '.' + i +
              '" aria-label="' + field + (axis === 'col' ? '宽度' : '高度') + '"></div>' +
              '<button class="index ' + axis + '" data-axis="' + axis + '" data-index="' + i +
              '" title="选中' + field + '">' + (i + 1) + '</button>';
          }).join('')).join('');
      }
      Object.assign(get('select-all').style, { left: px(left - 31), top: px(top - 31) });
      get('select-all').setAttribute('aria-pressed', String(this.selected.length === layout.count));
      for (const axis of ['col', 'row']) {
        const col = axis === 'col';
        const centers = ticks[axis].map(tick => tick.start + tick.size / 2);
        const counts = new Map();
        this.selected.forEach(door => counts.set(door[axis], (counts.get(door[axis]) || 0) + 1));
        const important = new Set(counts.keys());
        const visible = visibleTicks(centers, col ? 83 : 32, important);
        const numbered = visibleTicks(centers, 27, important);
        this.rulers.querySelectorAll('.rule.' + axis).forEach((rule, i) => {
          const tick = ticks[axis][i];
          const input = rule.firstElementChild;
          const number = rule.nextElementSibling;
          input.hidden = !visible.has(i);
          number.hidden = !numbered.has(i);
          number.setAttribute('aria-pressed', String(counts.get(i) === (col ? this.state.params.rows : this.state.params.cols)));
          input.readOnly = ticks[axis].length === 1;
          this.setInput(input, col ? layout.widths[i] : layout.heights[i], axis);
          if (col) {
            Object.assign(rule.style, { left: px(tick.start), width: px(tick.size), top: px(top - 55) });
            Object.assign(number.style, { left: px(centers[i]), top: px(top - 31) });
          } else {
            Object.assign(rule.style, { top: px(tick.start), height: px(tick.size), left: px(left - 82) });
            Object.assign(number.style, { top: px(centers[i]), left: px(left - 31) });
          }
        });
      }
    }

    context() {
      const count = this.selected.length;
      const single = count === 1 && this.selected[0];
      get('shortcuts').hidden = count !== 0;
      get('batch').hidden = count < 2;
      get('pair').hidden = !this.state.can_pair;
      get('open-tiny').hidden = !single || !this.nodes.get(single.id).classList.contains('tiny');
      let text = '点门扇中央改开向，点板面选中，双击打开设置。';
      if (single) text = '已选 1 扇　' + dimension(single.w, 'col') + ' × ' + precision(single.h) + ' mm';
      if (count > 1) {
        const rows = [...new Set(this.selected.map(d => d.row + 1))];
        const cols = [...new Set(this.selected.map(d => d.col + 1))];
        text = '已选 ' + count + ' 扇';
        if (rows.length + cols.length <= 8) text += '　' + rows.join('、') + ' 行 · ' + cols.join('、') + ' 列';
      }
      get('selection-summary').textContent = text;
    }

    choose(ids, toggle = false, popupId = null) {
      this.closePopup();
      this.popupId = popupId;
      this.submit({ type: 'select', ids, toggle });
    }

    closePopup() {
      this.popupId = null;
      this.popup.hidden = true;
      this.batch(false);
    }

    batch(show) {
      get('batch-menu').hidden = !show;
      get('batch').setAttribute('aria-expanded', String(show));
    }

    refreshPopup() {
      if (!this.popupId) return;
      const door = this.selected.find(d => d.id === this.popupId);
      if (!door) return;
      const sizes = get('door-sizes');
      if (sizes.dataset.id !== door.id) {
        sizes.dataset.id = door.id;
        get('door-position').textContent = '第 ' + (door.row + 1) + ' 行 · 第 ' + (door.col + 1) + ' 列';
        sizes.innerHTML = ['col', 'row'].map(axis =>
          '<label>第 ' + (door[axis] + 1) + (axis === 'col' ? ' 列宽度' : ' 行高度') +
          '<span class="unit"><input inputmode="decimal" data-key="' + axis + '.' + door[axis] +
          '"><small>mm</small></span></label>').join('');
      }
      sizes.querySelectorAll('input').forEach(input => {
        const axis = input.dataset.key.split('.')[0];
        input.readOnly = this.state.layout.neighbors[axis][door[axis]] === null;
        this.setInput(input, axis === 'col' ? door.w : door.h, axis);
      });
      this.popup.querySelectorAll('[data-opening]').forEach(button => {
        button.setAttribute('aria-pressed', String(button.dataset.opening === door.opening));
      });
      this.popup.hidden = false;
      this.placePopup();
    }

    placePopup() {
      if (this.popup.hidden) return;
      const door = this.nodes.get(this.popupId);
      const area = get('canvas').getBoundingClientRect();
      const anchor = door.classList.contains('tiny') ? door : door.querySelector('.pill');
      const r = anchor.getBoundingClientRect();
      const box = { left: r.left - area.left, right: r.right - area.left, top: r.top - area.top, bottom: r.bottom - area.top };
      this.popup.style.maxHeight = px(area.height - 16);
      this.popup.classList.toggle('short', this.popup.scrollHeight > this.popup.clientHeight);
      const pos = popupPosition(area.width, area.height, this.popup.getBoundingClientRect(), box);
      this.popup.classList.toggle('reverse', pos.reverse);
      this.popup.style.setProperty('--tip', px(pos.tip));
      Object.assign(this.popup.style, { top: px(pos.top), left: px(pos.left) });
    }

    highlight(key) {
      const [axis, index] = (key || '').split('.');
      const i = Number(index);
      const other = this.state?.layout?.neighbors[axis]?.[i];
      this.rulers.querySelectorAll('.active').forEach(el => el.classList.remove('active'));
      this.plan.querySelectorAll('.affected').forEach(el => el.classList.remove('affected'));
      if (other == null) return;
      this.rulers.querySelector('[data-key="' + key + '"]').parentNode.classList.add('active');
      for (const door of this.state.layout.doors) {
        if (door[axis] === i || door[axis] === other) this.nodes.get(door.id).classList.add('affected');
      }
    }

    zoomTo(zoom, event) {
      const rect = this.viewport.getBoundingClientRect();
      const x = event ? event.clientX - rect.left : rect.width / 2;
      const y = event ? event.clientY - rect.top : rect.height / 2;
      const old = this.plan.getBoundingClientRect();
      const next = Math.max(0.25, Math.min(6, zoom));
      this.zoom = next;
      this.arrange();
      const now = this.plan.getBoundingClientRect();
      if (old.width && old.height) {
        this.viewport.scrollLeft += now.left + (x + rect.left - old.left) * now.width / old.width - x - rect.left;
        this.viewport.scrollTop += now.top + (y + rect.top - old.top) * now.height / old.height - y - rect.top;
      }
    }

    bind() {
      get('zoom-in').onclick = () => this.zoomTo(this.zoom * 1.2);
      get('zoom-out').onclick = () => this.zoomTo(this.zoom / 1.2);
      get('fit').onclick = () => this.zoomTo(1);
      this.viewport.onwheel = event => {
        event.preventDefault();
        this.zoomTo(event.deltaY < 0 ? this.zoom * 1.1 : this.zoom / 1.1, event);
      };
      this.viewport.onscroll = () => this.placePopup();
      this.rulers.onclick = event => {
        const button = event.target.closest('button');
        if (!button) return;
        const { axis, index } = button.dataset;
        const doors = this.state.layout.doors.filter(door => !axis || door[axis] === Number(index));
        this.choose(doors.map(door => door.id), event.ctrlKey);
      };
      this.viewport.onclick = event => {
        if (this.framed) { this.framed = false; return; }
        if (event.target.closest('#rulers, input')) return;
        const node = event.target.closest('.door');
        if (!node) return this.choose([]);
        const id = node.dataset.door;
        const open = event.target.closest('.pill') || event.detail === 2;
        this.choose([id], !open && event.ctrlKey, open ? id : null);
      };
      this.plan.onkeydown = event => {
        if (event.target.matches('.door') && ['Enter', ' '].includes(event.key)) {
          event.preventDefault();
          const id = event.target.dataset.door;
          this.choose([id], event.ctrlKey, event.key === 'Enter' ? id : null);
        }
      };
      get('close-settings').onclick = () => this.closePopup();
      get('open-tiny').onclick = () => this.choose([this.selected[0].id], false, this.selected[0].id);
      get('pair').onclick = () => { this.closePopup(); this.submit({ type: 'pair' }); };
      get('batch').onclick = () => this.batch(get('batch-menu').hidden);
      for (const id of ['opening-cards', 'batch-menu']) {
        get(id).onclick = event => {
          const button = event.target.closest('button');
          if (!button) return;
          const opening = button.dataset.opening;
          this.submit(id === 'opening-cards' ? { type: 'opening', id: this.popupId, opening } :
            { type: 'batch_opening', opening });
          this.closePopup();
        };
      }
      document.addEventListener('pointerdown', event => {
        if (!event.target.closest('#settings, #actions')) this.closePopup();
      });
      document.addEventListener('focusin', event => this.highlight(event.target.dataset.key));
      document.addEventListener('focusout', () => this.highlight(null));
      this.bindFrame();
    }

    bindFrame() {
      let start;
      const marquee = get('marquee');
      this.sheet.onpointerdown = event => {
        this.framed = false;
        if (event.button || event.target.closest('button, input') || !this.state?.layout) return;
        start = { x: event.clientX, y: event.clientY, toggle: event.ctrlKey };
      };
      this.sheet.onpointermove = event => {
        if (!start || !(event.buttons & 1)) return;
        if (Math.hypot(event.clientX - start.x, event.clientY - start.y) < 4 && !this.framed) return;
        this.sheet.setPointerCapture(event.pointerId);
        this.framed = true;
        const sheet = this.sheet.getBoundingClientRect();
        const box = { left: Math.min(start.x, event.clientX), right: Math.max(start.x, event.clientX),
          top: Math.min(start.y, event.clientY), bottom: Math.max(start.y, event.clientY) };
        Object.assign(marquee.style, { left: px(box.left - sheet.left), top: px(box.top - sheet.top),
          width: px(box.right - box.left), height: px(box.bottom - box.top) });
        marquee.hidden = false;
        for (const node of this.nodes.values()) node.classList.toggle('framed', contained(box, node.getBoundingClientRect()));
      };
      const finish = commit => {
        if (!start) return;
        const framed = [...this.plan.querySelectorAll('.framed')];
        framed.forEach(node => node.classList.remove('framed'));
        if (commit && this.framed) this.choose(framed.map(node => node.dataset.door), start.toggle);
        marquee.hidden = true;
        start = null;
      };
      this.sheet.onpointerup = () => finish(true);
      this.sheet.onpointercancel = () => finish(false);
    }
  }

  return { Preview, contained, popupPosition, visibleTicks, dimension, precision };
})();

if (typeof module !== 'undefined') module.exports = DoorCanvas;
