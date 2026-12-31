(function () {
  'use strict';

  var OPENING_ORDER = ['left', 'right', 'up', 'down'];
  var OPENING_META = {
    left: { label: '左开', arrow: '←' },
    right: { label: '右开', arrow: '→' },
    up: { label: '上开', arrow: '↑' },
    down: { label: '下开', arrow: '↓' }
  };
  var DIRS = ['top', 'right', 'bottom', 'left'];
  var DIR_GROUPS = ['extension', 'gap', 'edge_band_door', 'edge_band_board'];
  var STATIC_NUMBER_IDS = [
    'blank_top', 'blank_bottom', 'inset_depth', 'door_thickness',
    'depth', 'divider_thickness', 'divider_depth',
    'extension_top', 'extension_right', 'extension_bottom', 'extension_left',
    'gap_top', 'gap_right', 'gap_bottom', 'gap_left',
    'edge_band_door_top', 'edge_band_door_right', 'edge_band_door_bottom', 'edge_band_door_left',
    'edge_band_board_top', 'edge_band_board_right', 'edge_band_board_bottom', 'edge_band_board_left'
  ];
  var CHANGE_RECOMPUTE_IDS = STATIC_NUMBER_IDS.concat(['cols', 'rows', 'cabinet_name']);

  var state = null;
  var planBounds = null;
  var currentView = 'doors';
  var selectedConfig = '';
  var requestSeq = 0;
  var lastAppliedSeq = 0;
  var pendingConfirmSeq = null;
  var localNotice = null;
  var fitQueued = false;

  // ---------------- 基础工具 ----------------

  function $(id) {
    return document.getElementById(id);
  }

  function escapeHtml(value) {
    return String(value === null || value === undefined ? '' : value)
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#39;');
  }

  function formatMm(value, digits) {
    var d = digits === undefined ? 1 : digits;
    var n = Number(value);
    if (!isFinite(n)) return '—';
    var s = n.toFixed(d);
    if (s.indexOf('.') >= 0) {
      s = s.replace(/0+$/, '').replace(/\.$/, '');
    }
    if (s === '-0' || s === '') s = '0';
    return s;
  }

  function formatInput(value) {
    var n = Number(value);
    if (!isFinite(n)) return '';
    return String(Number(n.toFixed(2)));
  }

  function sumValues(values) {
    var total = 0;
    (values || []).forEach(function (v) {
      var n = Number(v);
      if (isFinite(n)) total += n;
    });
    return total;
  }

  function uniqueRounded(values, digits) {
    var seen = {};
    var out = [];
    (values || []).forEach(function (v) {
      var n = Number(v);
      if (!isFinite(n)) return;
      var key = n.toFixed(digits);
      if (!Object.prototype.hasOwnProperty.call(seen, key)) {
        seen[key] = true;
        out.push(Number(key));
      }
    });
    return out;
  }

  function clampInt(value, min, max) {
    var n = parseInt(value, 10);
    if (!isFinite(n)) n = min;
    return Math.min(max, Math.max(min, n));
  }

  function setValue(id, value) {
    var el = $(id);
    if (el) el.value = value === null || value === undefined ? '' : String(value);
  }

  function setNumberValue(id, value) {
    var el = $(id);
    if (el) el.value = formatInput(value);
  }

  function readNum(id) {
    var el = $(id);
    if (!el) return '';
    var raw = String(el.value).trim();
    if (raw === '') return '';
    var n = Number(raw);
    return isFinite(n) ? n : '';
  }

  function readInt(id, fallback) {
    var el = $(id);
    if (!el) return fallback;
    var raw = String(el.value).trim();
    if (raw === '') return fallback;
    var n = parseInt(raw, 10);
    return isFinite(n) ? n : fallback;
  }

  // ---------------- 与 SketchUp 的 JSON 桥接 ----------------

  function bridgeAvailable() {
    return typeof window.sketchup !== 'undefined' && window.sketchup !== null;
  }

  function invokeRuby(action, payload) {
    if (!bridgeAvailable()) {
      throw new Error('未检测到 SketchUp 回调接口');
    }
    requestSeq += 1;
    var body = { seq: requestSeq };
    if (payload) {
      Object.keys(payload).forEach(function (key) {
        body[key] = payload[key];
      });
    }
    window.sketchup[action](JSON.stringify(body));
    return requestSeq;
  }

  function setLocalNotice(text, kind) {
    localNotice = { text: String(text || ''), kind: kind || 'info' };
    if (state) {
      renderMessages();
      updateConfirmButton();
    } else {
      showBootError(localNotice.text);
    }
  }

  function callRuby(action, payload) {
    try {
      return invokeRuby(action, payload);
    } catch (err) {
      pendingConfirmSeq = null;
      setLocalNotice('与 SketchUp 通信失败：' + err.message, 'error');
      return null;
    }
  }

  // ---------------- 状态应用与表单读写 ----------------

  function applyState(payload) {
    if (!payload || !payload.params || !payload.space || !payload.layout) return;
    if (payload.seq !== null && payload.seq !== undefined) {
      if (pendingConfirmSeq !== null && payload.seq >= pendingConfirmSeq) {
        pendingConfirmSeq = null;
      }
      if (payload.seq < lastAppliedSeq) return;
      lastAppliedSeq = payload.seq;
    }

    state = {
      space: payload.space,
      params: payload.params,
      layout: payload.layout,
      configs: payload.configs || [],
      app: payload.app || {}
    };

    if (payload.config_selected) {
      selectedConfig = payload.config_selected;
      var nameInput = $('config-name');
      if (nameInput) nameInput.value = payload.config_selected;
    }

    localNotice = payload.notice
      ? { text: String(payload.notice), kind: payload.notice_kind || 'info' }
      : null;

    renderAll();
  }

  function onBridgeError(payload) {
    payload = payload || {};
    if (pendingConfirmSeq !== null && payload.seq === pendingConfirmSeq) {
      pendingConfirmSeq = null;
    }
    var message = payload.message ? String(payload.message) : '操作失败';
    if (!state) {
      showBootError(message);
      return;
    }
    setLocalNotice(message, 'error');
  }

  function fillForm(p) {
    setValue('cabinet_name', p.cabinet_name || '');
    setValue('cols', p.cols);
    setValue('rows', p.rows);
    STATIC_NUMBER_IDS.forEach(function (id) {
      if (id.indexOf('extension_') === 0 || id.indexOf('gap_') === 0 ||
          id.indexOf('edge_band_door_') === 0 || id.indexOf('edge_band_board_') === 0) {
        return;
      }
      setNumberValue(id, p[id]);
    });

    var mountOverlay = $('mount_overlay');
    var mountInset = $('mount_inset');
    if (mountOverlay && mountInset) {
      mountOverlay.checked = p.mount === 'overlay';
      mountInset.checked = p.mount === 'inset';
    }

    DIR_GROUPS.forEach(function (group) {
      var obj = p[group] || {};
      DIRS.forEach(function (dir) {
        setNumberValue(group + '_' + dir, obj[dir]);
      });
    });

    var smart = $('smart_depth');
    if (smart) smart.checked = !!p.smart_depth;

    updateDisabledStates();
  }

  function updateDisabledStates() {
    var mountInset = $('mount_inset') && $('mount_inset').checked;
    var insetDepth = $('inset_depth');
    if (insetDepth) {
      insetDepth.disabled = !mountInset;
      insetDepth.title = mountInset ? '' : '仅内嵌安装时生效';
    }
    DIRS.forEach(function (dir) {
      var ext = $('extension_' + dir);
      if (ext) {
        ext.disabled = !!mountInset;
        ext.title = mountInset ? '内嵌安装不使用外盖延伸' : '';
      }
    });
    var smart = $('smart_depth') && $('smart_depth').checked;
    var dividerDepth = $('divider_depth');
    if (dividerDepth) {
      dividerDepth.disabled = !!smart;
      dividerDepth.title = smart ? '智能深度开启时自动等于总深' : '';
    }
  }

  function collectParams() {
    var base = state.params;
    var p = JSON.parse(JSON.stringify(base));

    p.cabinet_name = String($('cabinet_name').value || '').trim().slice(0, 40);

    var cols = clampInt(readInt('cols', 1), 1, 9);
    var rows = clampInt(readInt('rows', 1), 1, 9);
    if (cols !== base.cols) p.col_widths = [];
    if (rows !== base.rows) p.row_heights = [];
    p.cols = cols;
    p.rows = rows;

    p.blank_top = readNum('blank_top');
    p.blank_bottom = readNum('blank_bottom');
    p.inset_depth = readNum('inset_depth');
    p.door_thickness = readNum('door_thickness');
    p.depth = readNum('depth');
    p.divider_thickness = readNum('divider_thickness');
    p.divider_depth = readNum('divider_depth');
    p.smart_depth = !!($('smart_depth') && $('smart_depth').checked);

    var mount = document.querySelector('input[name="mount"]:checked');
    p.mount = mount ? mount.value : 'overlay';

    DIR_GROUPS.forEach(function (group) {
      if (!p[group] || typeof p[group] !== 'object') p[group] = {};
      DIRS.forEach(function (dir) {
        p[group][dir] = readNum(group + '_' + dir);
      });
    });

    // flip_normal / openings / divider_manual / shelf_manual 由对应操作直接修改 state.params 后带出。
    return p;
  }

  function sendRecompute() {
    if (!state) return;
    callRuby('recompute', { params: collectParams() });
  }

  // ---------------- 渲染入口 ----------------

  function renderAll() {
    if (!state) return;
    var versionTag = $('version-tag');
    if (versionTag) {
      var version = state.app && state.app.version ? state.app.version : '';
      versionTag.textContent = version ? 'su-door v' + version : 'su-door';
    }
    fillForm(state.params);
    renderAreaChip();
    renderPreviewSub();
    renderPriorityBar();
    renderPreview();
    renderSizeEditors();
    renderBoardControls();
    renderSpaceSummary();
    renderOrientation();
    renderLayoutSummary();
    renderConfigs();
    renderMessages();
    updateConfirmButton();
    scheduleFit();
  }

  function renderAreaChip() {
    var el = $('area-chip-text');
    if (!el) return;
    var sp = state.space;
    var p = state.params;
    el.textContent = formatMm(sp.width_mm) + ' × ' + formatMm(sp.height_mm) + ' mm · ' +
      sp.mode_label + ' · ' + p.cols + '×' + p.rows;
  }

  function renderPreviewSub() {
    var el = $('preview-sub');
    if (!el) return;
    el.textContent = currentView === 'doors'
      ? '点击门板切换开门方向（← → ↑ ↓ 循环）；悬停可查看单扇尺寸'
      : '立板与层板的实际分段；切换回「门板」可调整开门方向';
  }

  function renderPriorityBar() {
    var bar = $('priority-bar');
    if (!bar) return;
    var lay = state.layout;
    if (!lay.ok) {
      bar.innerHTML = '<span class="priority-pill muted">参数待修正</span>' +
        '<span class="priority-note">修正错误后自动预览排布与板件</span>';
      return;
    }
    var s = lay.summary || {};
    var counts = s.counts || {};
    var isShelf = s.priority === 'shelf';
    var autoDiv = (s.auto_dividers || []).filter(Boolean).length;
    var autoShelf = (s.auto_shelves || []).filter(Boolean).length;
    var manualDiv = (state.params.divider_manual || []).filter(function (v, i) {
      return v && !(s.auto_dividers || [])[i];
    }).length;
    var manualShelf = (state.params.shelf_manual || []).filter(function (v, i) {
      return v && !(s.auto_shelves || [])[i];
    }).length;

    var notes = [];
    if ((counts.dividers || 0) + (counts.shelves || 0) === 0) {
      notes.push('未启用立板或层板');
    } else {
      if (autoDiv + autoShelf > 0) notes.push('自动识别：立板 ' + autoDiv + ' 处、层板 ' + autoShelf + ' 处');
      if (manualDiv + manualShelf > 0) notes.push('手动附加：立板 ' + manualDiv + ' 处、层板 ' + manualShelf + ' 处');
    }

    var pill = isShelf
      ? '层板优先：层板整宽，立板分段'
      : '立板优先：立板整高，层板分段';
    bar.innerHTML = '<span class="priority-pill ' + (isShelf ? 'shelf' : 'divider') + '">' +
      escapeHtml(pill) + '</span>' +
      (notes.length ? '<span class="priority-note">' + escapeHtml(notes.join('；')) + '</span>' : '');
  }

  // ---------------- 预览画布 ----------------

  function computeBounds(sp, lay) {
    var minX = 0;
    var maxX = Number(sp.width_mm) || 0;
    var minY = 0;
    var maxY = Number(sp.height_mm) || 0;

    (lay.doors || []).forEach(function (d) {
      minX = Math.min(minX, d.x);
      maxX = Math.max(maxX, d.x + d.w);
      minY = Math.min(minY, d.y);
      maxY = Math.max(maxY, d.y + d.h);
    });
    (lay.boards || []).forEach(function (b) {
      minX = Math.min(minX, b.x);
      maxX = Math.max(maxX, b.x + b.w);
      minY = Math.min(minY, b.y);
      maxY = Math.max(maxY, b.y + b.h);
    });

    var spanX = Math.max(maxX - minX, 1);
    var spanY = Math.max(maxY - minY, 1);
    var padX = Math.max(spanX * 0.018, 1.5);
    var padY = Math.max(spanY * 0.018, 1.5);
    return {
      minX: minX - padX,
      maxX: maxX + padX,
      minY: minY - padY,
      maxY: maxY + padY
    };
  }

  function rectStyle(x, y, w, h) {
    var b = planBounds;
    var bw = b.maxX - b.minX;
    var bh = b.maxY - b.minY;
    var left = ((x - b.minX) / bw) * 100;
    var top = ((b.maxY - (y + h)) / bh) * 100;
    var width = (w / bw) * 100;
    var height = (h / bh) * 100;
    return 'left:' + left.toFixed(4) + '%;top:' + top.toFixed(4) + '%;width:' +
      width.toFixed(4) + '%;height:' + height.toFixed(4) + '%';
  }

  function renderPreview() {
    var canvas = $('plan-canvas');
    if (!canvas) return;
    var lay = state.layout;
    if (!lay.ok) {
      planBounds = null;
      canvas.innerHTML = '';
      return;
    }

    var sp = state.space;
    var p = state.params;
    planBounds = computeBounds(sp, lay);

    var html = '';
    var gridH = Math.max(0, sp.height_mm - p.blank_top - p.blank_bottom);

    html += '<div class="zone zone-wall" style="' + rectStyle(0, 0, sp.width_mm, sp.height_mm) + '"></div>';
    if (gridH > 0.001) {
      html += '<div class="zone zone-grid' + (p.mount === 'inset' ? ' is-inset' : '') +
        '" style="' + rectStyle(0, p.blank_bottom, sp.width_mm, gridH) + '"></div>';
    }
    if (p.blank_top > 0.001) {
      html += '<div class="zone zone-blank zone-blank-top" style="' +
        rectStyle(0, sp.height_mm - p.blank_top, sp.width_mm, p.blank_top) +
        '"><span>上留空 ' + escapeHtml(formatMm(p.blank_top)) + ' mm</span></div>';
    }
    if (p.blank_bottom > 0.001) {
      html += '<div class="zone zone-blank zone-blank-bottom" style="' +
        rectStyle(0, 0, sp.width_mm, p.blank_bottom) +
        '"><span>下留空 ' + escapeHtml(formatMm(p.blank_bottom)) + ' mm</span></div>';
    }

    if (currentView === 'doors') {
      var compact = p.cols >= 6 || p.rows >= 6;
      var tiny = p.cols >= 8 || p.rows >= 8;
      (lay.doors || []).forEach(function (d) {
        var meta = OPENING_META[d.opening] || OPENING_META.left;
        var cls = 'door-chip' + (compact ? ' compact' : '') + (tiny ? ' tiny' : '');
        var title = '门板 ' + (d.row + 1) + '-' + (d.col + 1) + ' · ' + meta.label + ' · ' +
          formatMm(d.w) + ' × ' + formatMm(d.h) + ' × ' + formatMm(d.thickness) +
          ' mm（点击切换开门方向）';
        html += '<button type="button" class="' + cls + '" style="' +
          rectStyle(d.x, d.y, d.w, d.h) + '" data-row="' + d.row + '" data-col="' + d.col +
          '" title="' + escapeHtml(title) + '" aria-label="' + escapeHtml(title) + '">';
        if (!compact) {
          html += '<span class="door-index">' + (d.row + 1) + '-' + (d.col + 1) + '</span>';
        }
        html += '<span class="door-arrow" aria-hidden="true">' + meta.arrow + '</span>';
        if (!compact) {
          html += '<span class="door-size">' + escapeHtml(formatMm(d.w)) + ' × ' +
            escapeHtml(formatMm(d.h)) + '</span>';
        }
        html += '</button>';
      });
    } else {
      var boards = lay.boards || [];
      if (!boards.length) {
        html += '<div class="empty-boards">当前没有立板或层板<br><span>可在下方勾选分界位置手动添加</span></div>';
      } else {
        var segTotals = {};
        boards.forEach(function (b) {
          var key = b.kind + ':' + b.index;
          segTotals[key] = (segTotals[key] || 0) + 1;
        });
        boards.forEach(function (b) {
          var kindName = b.kind === 'divider' ? '立板' : '层板';
          var total = segTotals[b.kind + ':' + b.index] || 1;
          var label = kindName + ' ' + (b.index + 1);
          var title = kindName + ' ' + (b.index + 1) +
            (total > 1 ? ' · 第 ' + (b.segment + 1) + ' 段（共 ' + total + ' 段）' : '') +
            ' · ' + formatMm(b.w) + ' × ' + formatMm(b.h) + ' × ' + formatMm(b.thickness) +
            ' mm · 深 ' + formatMm(b.depth) + ' mm';
          var canLabel = b.kind === 'divider'
            ? (b.w >= 12 && b.h >= 90)
            : (b.h >= 12 && b.w >= 95);
          var cls = 'board-chip ' + b.kind + (canLabel ? '' : ' label-hidden');
          html += '<div class="' + cls + '" style="' + rectStyle(b.x, b.y, b.w, b.h) +
            '" title="' + escapeHtml(title) + '">';
          if (canLabel) {
            var text = (b.kind === 'shelf' && total > 1)
              ? label + ' · 段' + (b.segment + 1)
              : label;
            html += '<span class="board-label">' + escapeHtml(text) + '</span>';
          }
          html += '</div>';
        });
      }
    }

    canvas.innerHTML = html;
    // 先同步适配一次，避免首帧或后台标签页 rAF 节流导致预览画布长时间为零尺寸；
    // scheduleFit 仍保留，用于窗口缩放与舞台尺寸变化后的二次校正。
    fitPlan();
    scheduleFit();
  }

  function scheduleFit() {
    if (fitQueued) return;
    fitQueued = true;
    window.requestAnimationFrame(function () {
      fitQueued = false;
      fitPlan();
    });
  }

  function fitPlan() {
    var stage = $('plan-stage');
    var canvas = $('plan-canvas');
    if (!stage || !canvas || !planBounds) return;
    var availW = stage.clientWidth - 28;
    var availH = stage.clientHeight - 24;
    if (availW <= 20 || availH <= 20) return;
    var ratio = (planBounds.maxX - planBounds.minX) / (planBounds.maxY - planBounds.minY);
    if (!isFinite(ratio) || ratio <= 0) return;
    var w = availW;
    var h = w / ratio;
    if (h > availH) {
      h = availH;
      w = h * ratio;
    }
    canvas.style.width = Math.max(60, Math.round(w)) + 'px';
    canvas.style.height = Math.max(60, Math.round(h)) + 'px';
  }

  // ---------------- 列宽 / 行高编辑 ----------------

  function renderSizeEditors() {
    var p = state.params;
    renderSizeRow('col-size-row', 'col', '列宽', '列', p.col_widths || [], p.cols <= 1,
      p.cols <= 1 ? '单列自动占满画板宽度' : '修改后其余列按原比例分配剩余宽度');
    renderSizeRow('row-size-row', 'row', '行高', '行', p.row_heights || [], p.rows <= 1,
      p.rows <= 1 ? '单行自动占满扣除上下留空后的高度' : '修改后其余行按原比例分配剩余高度');
  }

  function renderSizeRow(containerId, kind, title, prefix, values, disabled, tooltip) {
    var container = $(containerId);
    if (!container) return;
    var html = '<div class="editor-label"><span class="editor-title">' + escapeHtml(title) +
      '</span><span class="editor-sum">合计 ' + escapeHtml(formatMm(sumValues(values))) +
      ' mm</span></div><div class="size-fields">';
    values.forEach(function (value, index) {
      html += '<label class="size-field" title="' + escapeHtml(tooltip) + '"><span>' +
        escapeHtml(prefix + (index + 1)) +
        '</span><span class="size-input-wrap"><input type="number" class="size-input" data-kind="' +
        kind + '" data-index="' + index + '" min="1" step="any" inputmode="decimal" value="' +
        escapeHtml(formatInput(value)) + '"' + (disabled ? ' disabled' : '') +
        '><em>mm</em></span></label>';
    });
    html += '</div>';
    container.innerHTML = html;
  }

  // ---------------- 板件手动勾选 ----------------

  function renderBoardControls() {
    var container = $('board-controls');
    if (!container) return;
    var p = state.params;
    var s = state.layout.summary || {};
    var autoDiv = s.auto_dividers || [];
    var autoShelf = s.auto_shelves || [];
    var manualDiv = p.divider_manual || [];
    var manualShelf = p.shelf_manual || [];
    var cols = p.cols;
    var rows = p.rows;
    var html = '';

    html += '<div class="board-group"><div class="board-group-title">立板 <span class="muted">' +
      (cols > 1 ? (cols - 1) + ' 处分界' : '') + '</span></div><div class="board-toggles">';
    if (cols <= 1) {
      html += '<span class="muted">单列，无立板分界</span>';
    } else {
      for (var i = 0; i < cols - 1; i += 1) {
        var dAuto = !!autoDiv[i];
        var dChecked = dAuto || !!manualDiv[i];
        var dTitle = dAuto
          ? '第 ' + (i + 1) + ' 列与第 ' + (i + 2) + ' 列之间：相邻门板向该侧开启，自动生成立板（不可取消）'
          : '第 ' + (i + 1) + ' 列与第 ' + (i + 2) + ' 列之间：手动勾选额外立板';
        html += '<label class="toggle-chip' + (dChecked ? ' is-checked' : '') +
          (dAuto ? ' is-auto' : '') + '" title="' + escapeHtml(dTitle) + '">' +
          '<input type="checkbox" class="board-toggle" data-kind="divider" data-index="' + i + '"' +
          (dChecked ? ' checked' : '') + (dAuto ? ' disabled' : '') + '><span>' +
          (i + 1) + '|' + (i + 2) + '</span>' + (dAuto ? '<em>自动</em>' : '') + '</label>';
      }
    }
    html += '</div></div>';

    html += '<div class="board-group"><div class="board-group-title">层板 <span class="muted">' +
      (rows > 1 ? (rows - 1) + ' 处分界' : '') + '</span></div><div class="board-toggles">';
    if (rows <= 1) {
      html += '<span class="muted">单行，无层板分界</span>';
    } else {
      for (var j = 0; j < rows - 1; j += 1) {
        var sAuto = !!autoShelf[j];
        var sChecked = sAuto || !!manualShelf[j];
        var sTitle = sAuto
          ? '第 ' + (j + 1) + ' 行与第 ' + (j + 2) + ' 行之间：相邻门板向该侧开启，自动生成层板（不可取消）'
          : '第 ' + (j + 1) + ' 行与第 ' + (j + 2) + ' 行之间：手动勾选额外层板';
        html += '<label class="toggle-chip' + (sChecked ? ' is-checked' : '') +
          (sAuto ? ' is-auto' : '') + '" title="' + escapeHtml(sTitle) + '">' +
          '<input type="checkbox" class="board-toggle" data-kind="shelf" data-index="' + j + '"' +
          (sChecked ? ' checked' : '') + (sAuto ? ' disabled' : '') + '><span>' +
          (j + 1) + '|' + (j + 2) + '</span>' + (sAuto ? '<em>自动</em>' : '') + '</label>';
      }
    }
    html += '</div></div>';
    html += '<p class="board-hint">「自动」由相邻门板开启方向触发，不可取消；其余分界可手动勾选为额外立板 / 层板。</p>';
    container.innerHTML = html;
  }

  // ---------------- 右侧摘要 ----------------

  function renderSpaceSummary() {
    var box = $('space-summary');
    if (!box) return;
    var sp = state.space;
    var p = state.params;
    var forward = sp.depth_forward_mm
      ? formatMm(sp.depth_forward_mm) + ' mm'
      : '未探测（按 550）';
    var reverse = sp.depth_reverse_mm
      ? formatMm(sp.depth_reverse_mm) + ' mm'
      : '未探测（按 550）';
    var rows = [
      ['画板尺寸', formatMm(sp.width_mm) + ' × ' + formatMm(sp.height_mm) + ' mm', true],
      ['拾取方式', sp.mode_label + '拾取', false],
      ['内侧深度', forward, false],
      ['外侧深度', reverse, false],
      ['上下留空', '上 ' + formatMm(p.blank_top) + ' / 下 ' + formatMm(p.blank_bottom) + ' mm', false]
    ];
    box.innerHTML = rows.map(function (row) {
      return '<dt>' + escapeHtml(row[0]) + '</dt><dd' + (row[2] ? ' class="strong"' : '') +
        '>' + escapeHtml(row[1]) + '</dd>';
    }).join('');
  }

  function renderOrientation() {
    var box = $('orientation-info');
    var btn = $('btn-flip');
    if (!box || !btn) return;
    var sp = state.space;
    var flip = !!state.params.flip_normal;
    var n = (sp.n || [0, 0, 0]).map(function (v) {
      return flip ? -v : v;
    });
    var vec = n.map(function (v) { return formatMm(v, 3); }).join(', ');
    box.innerHTML = '<div class="orientation-status"><span class="orient-dot' +
      (flip ? ' flipped' : '') + '"></span>' +
      (flip ? '已翻转（与拾取时相反）' : '与拾取时一致') +
      '</div><div class="orientation-vector" title="当前外法线方向">外法线 n = (' +
      escapeHtml(vec) + ')</div>';
    btn.textContent = flip ? '恢复原朝向' : '翻转朝向';
    btn.classList.toggle('is-active', flip);
  }

  function summaryRow(label, value, options) {
    options = options || {};
    var html = '<dt>' + escapeHtml(label) + '</dt><dd' + (options.strong ? ' class="strong"' : '') + '>' +
      escapeHtml(value);
    if (options.sub) html += '<span class="sub">' + escapeHtml(options.sub) + '</span>';
    html += '</dd>';
    return html;
  }

  function renderLayoutSummary() {
    var box = $('layout-summary');
    if (!box) return;
    var lay = state.layout;
    if (!lay.ok) {
      box.innerHTML = '<dt>状态</dt><dd class="muted">请先修正参数错误</dd>';
      return;
    }
    var s = lay.summary || {};
    var counts = s.counts || {};
    var p = state.params;
    var sp = state.space;
    var widths = uniqueRounded(s.door_widths, 1);
    var heights = uniqueRounded(s.door_heights, 1);
    var single;
    if (widths.length === 1 && heights.length === 1) {
      single = formatMm(widths[0]) + ' × ' + formatMm(heights[0]) + ' mm';
    } else if (widths.length === 1) {
      single = '宽 ' + formatMm(widths[0]) + ' × 高 ' +
        heights.map(function (v) { return formatMm(v); }).join(' / ') + ' mm';
    } else if (heights.length === 1) {
      single = '宽 ' + widths.map(function (v) { return formatMm(v); }).join(' / ') +
        ' × 高 ' + formatMm(heights[0]) + ' mm';
    } else {
      single = '宽 ' + widths.map(function (v) { return formatMm(v); }).join('/') +
        ' × 高 ' + heights.map(function (v) { return formatMm(v); }).join('/') + ' mm';
    }

    var cabinetName = String(p.cabinet_name || '').trim();
    var groupName = cabinetName || ('柜门 ' + formatMm(sp.width_mm) + '×' + formatMm(sp.height_mm));
    var isOverlay = p.mount === 'overlay';
    var isShelf = s.priority === 'shelf';
    var autoDiv = (s.auto_dividers || []).filter(Boolean).length;
    var autoShelf = (s.auto_shelves || []).filter(Boolean).length;
    var hasAutoHint = (autoDiv + autoShelf) > 0;
    var autoText = hasAutoHint
      ? [autoDiv ? '立板 ' + autoDiv + ' 处' : '', autoShelf ? '层板 ' + autoShelf + ' 处' : '']
        .filter(Boolean).join(' · ')
      : '无';

    var rows = [];
    rows.push(summaryRow('柜体组名', groupName));
    rows.push(summaryRow('安装方式', isOverlay ? '外盖' : '内嵌', {
      sub: isOverlay
        ? '门板厚 ' + formatMm(s.door_thickness) + ' mm，凸出画板'
        : '退入 ' + formatMm(s.inset_depth) + ' mm，门板厚 ' + formatMm(s.door_thickness) + ' mm'
    }));
    rows.push(summaryRow('单扇门板', single, { strong: true }));
    rows.push(summaryRow('门板总数', (counts.doors || 0) + ' 扇', {
      sub: p.cols + ' 列 × ' + p.rows + ' 行'
    }));
    rows.push(summaryRow('门板总尺寸', formatMm(s.door_total_w) + ' × ' + formatMm(s.door_total_h) + ' mm'));
    rows.push(summaryRow('切割优先', isShelf ? '层板优先' : '立板优先', {
      sub: isShelf ? '层板整宽，立板被层板分段' : '立板整高，层板被立板分段'
    }));
    rows.push(summaryRow('立板 / 层板', (counts.dividers || 0) + ' 段 / ' + (counts.shelves || 0) + ' 段', {
      sub: '厚 ' + formatMm(s.divider_thickness) + ' · 深 ' + formatMm(s.divider_depth) + ' mm'
    }));
    rows.push(summaryRow('自动板件', autoText));
    box.innerHTML = rows.join('');
  }

  // ---------------- 配置与消息 ----------------

  function updateConfigButtons() {
    var select = $('config-select');
    var has = !!(select && select.value);
    if ($('btn-load')) $('btn-load').disabled = !has;
    if ($('btn-delete')) $('btn-delete').disabled = !has;
  }

  function renderConfigs() {
    var select = $('config-select');
    if (!select) return;
    var names = state.configs || [];
    select.innerHTML = '';
    var placeholder = document.createElement('option');
    placeholder.value = '';
    placeholder.textContent = names.length ? '— 选择已保存配置 —' : '— 暂无已保存配置 —';
    select.appendChild(placeholder);
    names.forEach(function (name) {
      var option = document.createElement('option');
      option.value = name;
      option.textContent = name;
      select.appendChild(option);
    });
    if (!selectedConfig || names.indexOf(selectedConfig) < 0) selectedConfig = '';
    select.value = selectedConfig;
    updateConfigButtons();
  }

  function noticeClass(kind) {
    if (kind === 'error' || kind === 'success' || kind === 'warn' || kind === 'info') return kind;
    return 'info';
  }

  function renderMessages() {
    var box = $('message-panel');
    var overlay = $('plan-overlay');
    if (!box || !state) return;
    var lay = state.layout;
    var errors = lay.errors || [];
    var warnings = lay.warnings || [];
    var html = '';

    if (errors.length) {
      html += '<div class="msg msg-error"><div class="msg-title">参数需要调整</div><ul>' +
        errors.map(function (e) { return '<li>' + escapeHtml(e) + '</li>'; }).join('') + '</ul></div>';
    }
    if (warnings.length) {
      html += '<div class="msg msg-warn"><div class="msg-title">提示</div><ul>' +
        warnings.map(function (w) { return '<li>' + escapeHtml(w) + '</li>'; }).join('') + '</ul></div>';
    }
    if (localNotice && localNotice.text) {
      html += '<div class="msg msg-' + noticeClass(localNotice.kind) + '">' +
        escapeHtml(localNotice.text) + '</div>';
    }
    box.innerHTML = html;
    box.hidden = html === '';

    if (overlay) {
      if (lay.ok) {
        overlay.hidden = true;
        overlay.innerHTML = '';
      } else {
        overlay.hidden = false;
        overlay.innerHTML = '<div class="overlay-card"><div class="overlay-icon">!</div>' +
          '<div class="overlay-title">当前参数无法生成</div>' +
          '<div class="overlay-text">' + escapeHtml(errors[0] || '请检查参数设置') + '</div>' +
          '<div class="overlay-hint">' +
          (errors.length > 1 ? '共有 ' + errors.length + ' 项问题，请查看右侧提示' : '修正后预览会自动更新') +
          '</div></div>';
      }
    }
  }

  function updateConfirmButton() {
    var btn = $('btn-confirm');
    if (!btn) return;
    if (pendingConfirmSeq !== null) {
      btn.disabled = true;
      btn.textContent = '生成中…';
      btn.title = '正在生成，请稍候';
      return;
    }
    var ready = !!(state && state.layout && state.layout.ok);
    btn.textContent = '确定生成';
    btn.disabled = !ready;
    btn.title = ready ? '生成门板与板件，并作为一个组加入模型' : '请先修正参数错误';
  }

  // ---------------- 事件绑定 ----------------

  function bindEvents() {
    CHANGE_RECOMPUTE_IDS.forEach(function (id) {
      var el = $(id);
      if (!el) return;
      el.addEventListener('change', function () {
        if (!state) return;
        sendRecompute();
      });
    });

    var smart = $('smart_depth');
    if (smart) {
      smart.addEventListener('change', function () {
        if (!state) return;
        updateDisabledStates();
        sendRecompute();
      });
    }

    Array.prototype.forEach.call(document.querySelectorAll('input[name="mount"]'), function (radio) {
      radio.addEventListener('change', function () {
        if (!state) return;
        updateDisabledStates();
        sendRecompute();
      });
    });

    var colRow = $('col-size-row');
    var rowRow = $('row-size-row');
    [colRow, rowRow].forEach(function (container) {
      if (!container) return;
      container.addEventListener('change', function (event) {
        var input = event.target && event.target.closest ? event.target.closest('.size-input') : null;
        if (!input || !state || input.disabled) return;
        var raw = String(input.value).trim();
        var value = Number(raw);
        if (raw === '' || !isFinite(value)) {
          renderSizeEditors();
          return;
        }
        var params = collectParams();
        callRuby('set_length', {
          params: params,
          kind: input.dataset.kind,
          index: Number(input.dataset.index),
          value: value
        });
      });
    });

    var boardControls = $('board-controls');
    if (boardControls) {
      boardControls.addEventListener('change', function (event) {
        var cb = event.target && event.target.closest ? event.target.closest('.board-toggle') : null;
        if (!cb || cb.disabled || !state) return;
        var idx = Number(cb.dataset.index);
        if (cb.dataset.kind === 'divider') {
          if (!Array.isArray(state.params.divider_manual)) state.params.divider_manual = [];
          state.params.divider_manual[idx] = !!cb.checked;
        } else if (cb.dataset.kind === 'shelf') {
          if (!Array.isArray(state.params.shelf_manual)) state.params.shelf_manual = [];
          state.params.shelf_manual[idx] = !!cb.checked;
        }
        sendRecompute();
      });
    }

    var canvas = $('plan-canvas');
    if (canvas) {
      canvas.addEventListener('click', function (event) {
        var btn = event.target && event.target.closest ? event.target.closest('.door-chip') : null;
        if (!btn || !state) return;
        cycleOpening(Number(btn.dataset.row), Number(btn.dataset.col));
      });
    }

    [$('tab-doors'), $('tab-boards')].forEach(function (tab) {
      if (!tab) return;
      tab.addEventListener('click', function () {
        var view = tab.dataset.view;
        if (view === currentView) return;
        currentView = view;
        $('tab-doors').classList.toggle('active', view === 'doors');
        $('tab-boards').classList.toggle('active', view === 'boards');
        $('tab-doors').setAttribute('aria-selected', view === 'doors' ? 'true' : 'false');
        $('tab-boards').setAttribute('aria-selected', view === 'boards' ? 'true' : 'false');
        renderPreviewSub();
        if (state) renderPreview();
      });
    });

    var flipBtn = $('btn-flip');
    if (flipBtn) {
      flipBtn.addEventListener('click', function () {
        if (!state) return;
        var p = collectParams();
        p.flip_normal = !state.params.flip_normal;
        var def = p.flip_normal
          ? Number(state.space.default_depth_reverse_mm)
          : Number(state.space.default_depth_forward_mm);
        if (!isFinite(def)) def = 550;
        p.depth = def;
        if (p.smart_depth) p.divider_depth = def;

        state.params.flip_normal = p.flip_normal;
        state.params.depth = def;
        if (p.smart_depth) state.params.divider_depth = def;
        setNumberValue('depth', def);
        if (p.smart_depth) setNumberValue('divider_depth', def);
        renderOrientation();
        if (p.smart_depth) updateDisabledStates();
        callRuby('recompute', { params: p });
      });
    }

    var configSelect = $('config-select');
    if (configSelect) {
      configSelect.addEventListener('change', function () {
        selectedConfig = configSelect.value;
        updateConfigButtons();
      });
    }

    var saveBtn = $('btn-save');
    if (saveBtn) {
      saveBtn.addEventListener('click', function () {
        if (!state) return;
        var input = $('config-name');
        var name = String(input.value || '').trim();
        if (!name) {
          setLocalNotice('请输入配置名称', 'error');
          input.focus();
          return;
        }
        callRuby('save_config', { name: name, params: collectParams() });
      });
    }

    var loadBtn = $('btn-load');
    if (loadBtn) {
      loadBtn.addEventListener('click', function () {
        if (!state) return;
        var name = configSelect ? configSelect.value : '';
        if (!name) return;
        callRuby('load_config', { name: name, params: collectParams() });
      });
    }

    var deleteBtn = $('btn-delete');
    if (deleteBtn) {
      deleteBtn.addEventListener('click', function () {
        if (!state) return;
        var name = configSelect ? configSelect.value : '';
        if (!name) return;
        callRuby('delete_config', { name: name });
      });
    }

    var configName = $('config-name');
    if (configName) {
      configName.addEventListener('keydown', function (event) {
        if (event.key === 'Enter') {
          event.preventDefault();
          if (saveBtn) saveBtn.click();
        }
      });
    }

    var cancelBtn = $('btn-cancel');
    if (cancelBtn) {
      cancelBtn.addEventListener('click', function () {
        callRuby('cancel', {});
      });
    }

    var confirmBtn = $('btn-confirm');
    if (confirmBtn) {
      confirmBtn.addEventListener('click', doConfirm);
    }

    document.addEventListener('keydown', function (event) {
      if (event.key === 'Escape') {
        event.preventDefault();
        callRuby('cancel', {});
      }
    });

    window.addEventListener('resize', scheduleFit);
    if (typeof ResizeObserver !== 'undefined') {
      var stage = $('plan-stage');
      if (stage) {
        try {
          var observer = new ResizeObserver(function () { scheduleFit(); });
          observer.observe(stage);
        } catch (err) {
          // ResizeObserver 仅用于优化，失败时仍由 window resize 与渲染时调度兜底。
        }
      }
    }
  }

  function cycleOpening(row, col) {
    if (!state || row < 0 || col < 0) return;
    var openings = state.params.openings;
    if (!Array.isArray(openings) || !Array.isArray(openings[row])) return;
    var current = openings[row][col];
    var idx = OPENING_ORDER.indexOf(current);
    var next = OPENING_ORDER[(idx + 1) % OPENING_ORDER.length];
    openings[row][col] = next;
    sendRecompute();
  }

  function doConfirm() {
    if (!state || pendingConfirmSeq !== null) return;
    if (!state.layout || !state.layout.ok) return;
    try {
      pendingConfirmSeq = invokeRuby('confirm', { params: collectParams() });
      updateConfirmButton();
    } catch (err) {
      pendingConfirmSeq = null;
      setLocalNotice('生成失败：' + err.message, 'error');
    }
  }

  // ---------------- 启动 ----------------

  function showBootError(message) {
    var el = $('boot-error');
    if (!el) return;
    el.hidden = false;
    el.innerHTML = '<div class="boot-error-card">' + escapeHtml(message) + '</div>';
  }

  function boot() {
    bindEvents();
    window.SuDoor = {
      on_state: function (payload) {
        try {
          applyState(payload);
        } catch (err) {
          console.error('[su-door] 界面更新异常', err);
          if (typeof window.console !== 'undefined') console.error(err && err.stack ? err.stack : err);
          setLocalNotice('界面更新失败：' + err.message, 'error');
        }
      },
      on_error: function (payload) {
        onBridgeError(payload);
      }
    };

    if (!bridgeAvailable()) {
      showBootError('未检测到 SketchUp 回调接口。请通过 SketchUp 顶部菜单「扩展 → su-door 柜门生成」打开本面板。');
      return;
    }
    var confirmBtn = $('btn-confirm');
    if (confirmBtn) confirmBtn.disabled = true;
    try {
      window.sketchup.dialog_ready(JSON.stringify({}));
    } catch (err) {
      showBootError('初始化失败：' + err.message);
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot);
  } else {
    boot();
  }
})();
