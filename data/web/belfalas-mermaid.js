/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */
(function () {
  "use strict";

  var SVG_NS = "http://www.w3.org/2000/svg";

  function svgEl(tag, attrs, text) {
    var node = document.createElementNS(SVG_NS, tag);
    if (attrs) {
      for (var k in attrs) {
        if (Object.prototype.hasOwnProperty.call(attrs, k) && attrs[k] !== undefined && attrs[k] !== null) {
          node.setAttribute(k, String(attrs[k]));
        }
      }
    }
    if (text !== undefined && text !== null) {
      node.textContent = String(text);
    }
    return node;
  }

  function createSvgRoot(w, h, prefixId) {
    var svg = svgEl("svg", {
      viewBox: "0 0 " + w + " " + h,
      width: "100%",
      style: "max-width:" + w + "px;max-height:62vh;height:auto;display:block;margin:0.6em auto;font-family:var(--font-body, system-ui, sans-serif);"
    });
    var defs = svgEl("defs");
    var marker = svgEl("marker", {
      id: prefixId + "-arrow",
      viewBox: "0 0 10 10",
      refX: "9",
      refY: "5",
      markerWidth: "7",
      markerHeight: "7",
      orient: "auto-start-reverse"
    });
    marker.appendChild(svgEl("path", { d: "M 0 1.5 L 10 5 L 0 8.5 z", fill: "var(--slide-accent, #3584e4)" }));
    defs.appendChild(marker);

    var markerOpen = svgEl("marker", {
      id: prefixId + "-open-arrow",
      viewBox: "0 0 10 10",
      refX: "9",
      refY: "5",
      markerWidth: "8",
      markerHeight: "8",
      orient: "auto"
    });
    markerOpen.appendChild(svgEl("path", {
      d: "M 1 1.5 L 9 5 L 1 8.5",
      fill: "none",
      stroke: "var(--slide-accent, #3584e4)",
      "stroke-width": "1.6"
    }));
    defs.appendChild(markerOpen);

    svg.appendChild(defs);
    return svg;
  }

  function parseNodeToken(tok) {
    var t = tok.trim();
    var m;
    if ((m = /^([A-Za-z0-9_.:-]+)\(\[([^\]]*)\]\)$/.exec(t))) {
      return { id: m[1], label: m[2].trim() || m[1], shape: "stadium" };
    }
    if ((m = /^([A-Za-z0-9_.:-]+)\(\(([^)]*)\)\)$/.exec(t))) {
      return { id: m[1], label: m[2].trim() || m[1], shape: "circle" };
    }
    if ((m = /^([A-Za-z0-9_.:-]+)\[\(([^)]*)\)\]$/.exec(t))) {
      return { id: m[1], label: m[2].trim() || m[1], shape: "cylinder" };
    }
    if ((m = /^([A-Za-z0-9_.:-]+)\[([^\]]*)\]$/.exec(t))) {
      return { id: m[1], label: stripQuotes(m[2]), shape: "rect" };
    }
    if ((m = /^([A-Za-z0-9_.:-]+)\(([^)]*)\)$/.exec(t))) {
      return { id: m[1], label: stripQuotes(m[2]), shape: "round" };
    }
    if ((m = /^([A-Za-z0-9_.:-]+)\{([^}]*)\}$/.exec(t))) {
      return { id: m[1], label: stripQuotes(m[2]), shape: "diamond" };
    }
    if (/^\[\*\]$/.test(t)) {
      return { id: "[*]", label: "", shape: "startend" };
    }
    return { id: t, label: t, shape: "rect" };
  }

  function stripQuotes(s) {
    var v = (s || "").trim();
    if ((v.startsWith('"') && v.endsWith('"')) || (v.startsWith("'") && v.endsWith("'"))) {
      return v.slice(1, -1);
    }
    return v;
  }

  function ensureNode(nodesMap, order, spec) {
    if (!nodesMap[spec.id]) {
      nodesMap[spec.id] = { id: spec.id, label: spec.label, shape: spec.shape, subgraph: spec.subgraph || null };
      order.push(spec.id);
    } else if (spec.label && spec.label !== spec.id) {
      nodesMap[spec.id].label = spec.label;
      nodesMap[spec.id].shape = spec.shape;
    }
    return nodesMap[spec.id];
  }

  function splitFlowSegments(line) {
    // Splits chained edges like A -->|yes| B --> C
    var edgeRx = /\s*(--\|[^|]*\|>|--\s+[^-]+\s+-->|==\s+[^=]+\s+==>|\.-+\s+[^.]+\s+\.-+>|-->\|[^|]*\||-.->\|[^|]*\||==>\|[^|]*\||-->|---|-.->|==>|--)\s*/g;
    var parts = [];
    var edges = [];
    var last = 0;
    var m;
    while ((m = edgeRx.exec(line)) !== null) {
      parts.push(line.slice(last, m.index).trim());
      var raw = m[1].trim();
      var label = "";
      var style = "solid";
      var arrow = true;
      if (raw.indexOf("-.") >= 0) style = "dotted";
      else if (raw.indexOf("==") >= 0) style = "thick";
      if (raw === "---" || raw === "--") arrow = false;

      var pipeM = /\|([^|]*)\|/.exec(raw);
      if (pipeM) {
        label = pipeM[1].trim();
      } else {
        var inlineM = /^(?:--|\.-|==)\s+(.+?)\s+(?:-->|->|\.-+>|==>)$/.exec(raw);
        if (inlineM) label = inlineM[1].trim();
      }
      edges.push({ label: label, style: style, arrow: arrow });
      last = edgeRx.lastIndex;
    }
    parts.push(line.slice(last).trim());
    return { parts: parts, edges: edges };
  }

  function renderFlowchart(lines, direction, prefixId) {
    var nodesMap = {};
    var order = [];
    var edges = [];
    var subgraphs = [];
    var currentSub = null;

    for (var i = 1; i < lines.length; i++) {
      var line = lines[i].trim();
      if (!line || line.startsWith("%%")) continue;
      if (line.startsWith("classDef ") || line.startsWith("style ") || line.startsWith("linkStyle ") || line.startsWith("class ")) {
        continue;
      }
      if (/^subgraph\b/i.test(line)) {
        var sgTitle = stripQuotes(line.replace(/^subgraph\s+/i, ""));
        currentSub = { id: "sg_" + subgraphs.length, title: sgTitle || "Group", nodeIds: [] };
        subgraphs.push(currentSub);
        continue;
      }
      if (line === "end") {
        currentSub = null;
        continue;
      }
      if (/^direction\s+(TD|TB|LR|RL|BT)/i.test(line)) {
        direction = line.split(/\s+/)[1].toUpperCase();
        continue;
      }

      var split = splitFlowSegments(line);
      if (split.edges.length === 0) {
        if (split.parts[0]) {
          var single = ensureNode(nodesMap, order, parseNodeToken(split.parts[0]));
          if (currentSub && currentSub.nodeIds.indexOf(single.id) < 0) currentSub.nodeIds.push(single.id);
        }
        continue;
      }

      for (var p = 0; p < split.edges.length; p++) {
        var lhs = split.parts[p];
        var rhs = split.parts[p + 1];
        if (!lhs || !rhs) continue;
        var lhsSpecs = lhs.split("&");
        var rhsSpecs = rhs.split("&");
        for (var li = 0; li < lhsSpecs.length; li++) {
          var fromNode = ensureNode(nodesMap, order, parseNodeToken(lhsSpecs[li]));
          if (currentSub && currentSub.nodeIds.indexOf(fromNode.id) < 0) currentSub.nodeIds.push(fromNode.id);
          for (var ri = 0; ri < rhsSpecs.length; ri++) {
            var toNode = ensureNode(nodesMap, order, parseNodeToken(rhsSpecs[ri]));
            if (currentSub && currentSub.nodeIds.indexOf(toNode.id) < 0) currentSub.nodeIds.push(toNode.id);
            edges.push({
              from: fromNode.id,
              to: toNode.id,
              label: split.edges[p].label,
              style: split.edges[p].style,
              arrow: split.edges[p].arrow
            });
          }
        }
      }
    }

    if (order.length === 0) return null;

    // Assign layers via Kahn / longest-path relaxation (cycle-safe)
    var layer = {};
    var indeg = {};
    var adj = {};
    for (var k = 0; k < order.length; k++) {
      var id = order[k];
      layer[id] = 0;
      indeg[id] = 0;
      adj[id] = [];
    }
    for (var ei = 0; ei < edges.length; ei++) {
      var e = edges[ei];
      if (e.from !== e.to) {
        adj[e.from].push(e.to);
        indeg[e.to]++;
      }
    }
    var queue = [];
    for (var qi = 0; qi < order.length; qi++) {
      if (indeg[order[qi]] === 0) queue.push(order[qi]);
    }
    if (queue.length === 0) queue.push(order[0]);

    var visited = {};
    var head = 0;
    while (head < queue.length) {
      var cur = queue[head++];
      visited[cur] = true;
      var nbrs = adj[cur];
      for (var ni = 0; ni < nbrs.length; ni++) {
        var nxt = nbrs[ni];
        if (layer[nxt] <= layer[cur]) {
          layer[nxt] = layer[cur] + 1;
        }
        indeg[nxt]--;
        if (indeg[nxt] <= 0 && !visited[nxt]) {
          queue.push(nxt);
        }
      }
    }

    var layers = [];
    var maxLayer = 0;
    for (var li2 = 0; li2 < order.length; li2++) {
      var nid = order[li2];
      var l = layer[nid] || 0;
      if (l > maxLayer) maxLayer = l;
      if (!layers[l]) layers[l] = [];
      layers[l].push(nodesMap[nid]);
    }

    var isHoriz = (direction === "LR" || direction === "RL");
    var isRev = (direction === "RL" || direction === "BT");
    if (isRev) layers.reverse();

    // Measure node boxes
    for (var mi = 0; mi < order.length; mi++) {
      var nd = nodesMap[order[mi]];
      if (nd.shape === "startend") {
        nd.w = 26;
        nd.h = 26;
      } else {
        var textLen = Math.max(4, (nd.label || nd.id).length);
        nd.w = Math.min(240, Math.max(96, textLen * 8.6 + 34));
        nd.h = nd.shape === "diamond" ? 64 : 44;
      }
    }

    var pad = 36;
    var layerGap = isHoriz ? 76 : 64;
    var siblingGap = isHoriz ? 34 : 36;

    var layerMajorSizes = [];
    var layerMinorSizes = [];
    var maxMinor = 0;

    for (var lIdx = 0; lIdx < layers.length; lIdx++) {
      var grp = layers[lIdx] || [];
      var maj = 0;
      var minTotal = 0;
      for (var gi = 0; gi < grp.length; gi++) {
        var gnode = grp[gi];
        var gMaj = isHoriz ? gnode.w : gnode.h;
        var gMin = isHoriz ? gnode.h : gnode.w;
        if (gMaj > maj) maj = gMaj;
        minTotal += gMin + (gi > 0 ? siblingGap : 0);
      }
      layerMajorSizes.push(maj);
      layerMinorSizes.push(minTotal);
      if (minTotal > maxMinor) maxMinor = minTotal;
    }

    var totalMajor = pad * 2;
    for (var lm = 0; lm < layerMajorSizes.length; lm++) {
      totalMajor += layerMajorSizes[lm] + (lm > 0 ? layerGap : 0);
    }
    var totalMinor = Math.max(220, maxMinor + pad * 2);

    var svgW = isHoriz ? totalMajor : totalMinor;
    var svgH = isHoriz ? totalMinor : totalMajor;

    var curMajor = pad;
    for (var lPos = 0; lPos < layers.length; lPos++) {
      var lNodes = layers[lPos] || [];
      var lMin = layerMinorSizes[lPos];
      var curMinor = (totalMinor - lMin) / 2;
      var lMaj = layerMajorSizes[lPos];
      for (var ni2 = 0; ni2 < lNodes.length; ni2++) {
        var nObj = lNodes[ni2];
        if (isHoriz) {
          nObj.x = curMajor + (lMaj - nObj.w) / 2;
          nObj.y = curMinor;
          curMinor += nObj.h + siblingGap;
        } else {
          nObj.x = curMinor;
          nObj.y = curMajor + (lMaj - nObj.h) / 2;
          curMinor += nObj.w + siblingGap;
        }
        nObj.cx = nObj.x + nObj.w / 2;
        nObj.cy = nObj.y + nObj.h / 2;
      }
      curMajor += lMaj + layerGap;
    }

    var svg = createSvgRoot(Math.round(svgW), Math.round(svgH), prefixId);

    // Draw subgraphs
    for (var sgi = 0; sgi < subgraphs.length; sgi++) {
      var sg = subgraphs[sgi];
      if (sg.nodeIds.length === 0) continue;
      var sx1 = Infinity, sy1 = Infinity, sx2 = -Infinity, sy2 = -Infinity;
      for (var sni = 0; sni < sg.nodeIds.length; sni++) {
        var sn = nodesMap[sg.nodeIds[sni]];
        if (!sn) continue;
        sx1 = Math.min(sx1, sn.x);
        sy1 = Math.min(sy1, sn.y);
        sx2 = Math.max(sx2, sn.x + sn.w);
        sy2 = Math.max(sy2, sn.y + sn.h);
      }
      if (isFinite(sx1)) {
        svg.appendChild(svgEl("rect", {
          x: sx1 - 14, y: sy1 - 26,
          width: (sx2 - sx1) + 28, height: (sy2 - sy1) + 40,
          rx: 10,
          fill: "rgba(128,128,128,0.08)",
          stroke: "var(--slide-fg-muted, #9ea4b3)",
          "stroke-dasharray": "5 4",
          "stroke-width": "1.2"
        }));
        svg.appendChild(svgEl("text", {
          x: sx1 - 4, y: sy1 - 10,
          fill: "var(--slide-fg-muted, #9ea4b3)",
          "font-size": "12",
          "font-weight": "600"
        }, sg.title));
      }
    }

    // Draw edges
    for (var ej = 0; ej < edges.length; ej++) {
      var ed = edges[ej];
      var src = nodesMap[ed.from];
      var dst = nodesMap[ed.to];
      if (!src || !dst) continue;

      var x1, y1, x2, y2, pathD, lx, ly;
      if (src.id === dst.id) {
        x1 = src.x + src.w;
        y1 = src.cy - 6;
        x2 = src.x + src.w;
        y2 = src.cy + 6;
        pathD = "M " + x1 + " " + y1 + " C " + (x1 + 38) + " " + (y1 - 22) + ", " + (x2 + 38) + " " + (y2 + 22) + ", " + x2 + " " + y2;
        lx = x1 + 36;
        ly = src.cy;
      } else if (isHoriz) {
        var forwardX = dst.cx >= src.cx;
        x1 = forwardX ? (src.x + src.w) : src.x;
        y1 = src.cy;
        x2 = forwardX ? dst.x : (dst.x + dst.w);
        y2 = dst.cy;
        var dx = Math.abs(x2 - x1) * 0.45;
        pathD = "M " + x1 + " " + y1 + " C " + (forwardX ? x1 + dx : x1 - dx) + " " + y1 + ", " + (forwardX ? x2 - dx : x2 + dx) + " " + y2 + ", " + x2 + " " + y2;
        lx = (x1 + x2) / 2;
        ly = (y1 + y2) / 2;
      } else {
        var forwardY = dst.cy >= src.cy;
        x1 = src.cx;
        y1 = forwardY ? (src.y + src.h) : src.y;
        x2 = dst.cx;
        y2 = forwardY ? dst.y : (dst.y + dst.h);
        var dy = Math.abs(y2 - y1) * 0.45;
        pathD = "M " + x1 + " " + y1 + " C " + x1 + " " + (forwardY ? y1 + dy : y1 - dy) + ", " + x2 + " " + (forwardY ? y2 - dy : y2 + dy) + ", " + x2 + " " + y2;
        lx = (x1 + x2) / 2;
        ly = (y1 + y2) / 2;
      }

      var pAttrs = {
        d: pathD,
        fill: "none",
        stroke: "var(--slide-accent, #3584e4)",
        "stroke-width": ed.style === "thick" ? "2.8" : "1.8"
      };
      if (ed.style === "dotted") pAttrs["stroke-dasharray"] = "5 4";
      if (ed.arrow) pAttrs["marker-end"] = "url(#" + prefixId + "-arrow)";
      svg.appendChild(svgEl("path", pAttrs));

      if (ed.label) {
        var lw = Math.max(28, ed.label.length * 7.2 + 14);
        svg.appendChild(svgEl("rect", {
          x: lx - lw / 2, y: ly - 10,
          width: lw, height: 20, rx: 5,
          fill: "var(--slide-bg, #18191e)",
          stroke: "var(--slide-accent, #3584e4)",
          "stroke-width": "0.8"
        }));
        svg.appendChild(svgEl("text", {
          x: lx, y: ly + 4,
          "text-anchor": "middle",
          fill: "var(--slide-fg, #f5f6fa)",
          "font-size": "11.5"
        }, ed.label));
      }
    }

    // Draw nodes
    for (var nk = 0; nk < order.length; nk++) {
      var node = nodesMap[order[nk]];
      if (node.shape === "startend") {
        svg.appendChild(svgEl("circle", {
          cx: node.cx, cy: node.cy, r: 11,
          fill: "var(--slide-accent, #3584e4)",
          stroke: "var(--slide-fg, #f5f6fa)",
          "stroke-width": "2"
        }));
        continue;
      }
      if (node.shape === "diamond") {
        var pts = node.cx + "," + node.y + " " + (node.x + node.w) + "," + node.cy + " " + node.cx + "," + (node.y + node.h) + " " + node.x + "," + node.cy;
        svg.appendChild(svgEl("polygon", {
          points: pts,
          fill: "var(--slide-surface, #24262e)",
          stroke: "var(--slide-accent, #3584e4)",
          "stroke-width": "1.8"
        }));
      } else if (node.shape === "circle") {
        var r = Math.max(node.w, node.h) / 2;
        svg.appendChild(svgEl("ellipse", {
          cx: node.cx, cy: node.cy, rx: node.w / 2, ry: node.h / 2 + 4,
          fill: "var(--slide-surface, #24262e)",
          stroke: "var(--slide-accent, #3584e4)",
          "stroke-width": "1.8"
        }));
      } else {
        var rx = (node.shape === "stadium") ? node.h / 2 : (node.shape === "round" ? 12 : 6);
        svg.appendChild(svgEl("rect", {
          x: node.x, y: node.y, width: node.w, height: node.h, rx: rx,
          fill: "var(--slide-surface, #24262e)",
          stroke: "var(--slide-accent, #3584e4)",
          "stroke-width": "1.8"
        }));
      }
      svg.appendChild(svgEl("text", {
        x: node.cx, y: node.cy + 4.5,
        "text-anchor": "middle",
        fill: "var(--slide-fg, #f5f6fa)",
        "font-size": "13.5",
        "font-weight": "500"
      }, node.label));
    }

    return svg;
  }

  function renderSequence(lines, prefixId) {
    var participants = [];
    var pMap = {};
    var events = [];

    function addPart(id, label) {
      if (!pMap[id]) {
        pMap[id] = { id: id, label: label || id, idx: participants.length };
        participants.push(pMap[id]);
      } else if (label) {
        pMap[id].label = label;
      }
      return pMap[id];
    }

    for (var i = 1; i < lines.length; i++) {
      var line = lines[i].trim();
      if (!line || line.startsWith("%%")) continue;
      var pm = /^(?:participant|actor)\s+([A-Za-z0-9_.-]+)(?:\s+as\s+(.+))?$/i.exec(line);
      if (pm) {
        addPart(pm[1], pm[2] ? pm[2].trim() : pm[1]);
        continue;
      }
      var nm = /^Note\s+(right of|left of|over)\s+([^:]+):(.*)$/i.exec(line);
      if (nm) {
        var targets = nm[2].split(",");
        var a1 = addPart(targets[0].trim());
        var a2 = targets[1] ? addPart(targets[1].trim()) : a1;
        events.push({ kind: "note", pos: nm[1].toLowerCase(), from: a1, to: a2, text: nm[3].trim() });
        continue;
      }
      var mm = /^([A-Za-z0-9_.-]+)\s*(-->>|->>|-->|->|--x|-x)\s*([A-Za-z0-9_.-]+)\s*:\s*(.*)$/.exec(line);
      if (mm) {
        var pFrom = addPart(mm[1]);
        var pTo = addPart(mm[3]);
        events.push({
          kind: "msg",
          from: pFrom,
          to: pTo,
          dashed: mm[2].startsWith("--"),
          open: mm[2].indexOf(">>") < 0,
          text: mm[4].trim()
        });
      }
    }

    if (participants.length === 0) return null;

    var colW = 165;
    var padX = 40;
    var boxW = 124;
    var boxH = 38;
    var topY = 24;
    var rowH = 48;
    var svgW = Math.max(340, padX * 2 + (participants.length - 1) * colW + boxW);
    var bodyStart = topY + boxH + 26;
    var bodyEnd = bodyStart + Math.max(1, events.length) * rowH + 16;
    var svgH = bodyEnd + boxH + 24;

    var svg = createSvgRoot(svgW, svgH, prefixId);

    for (var pi = 0; pi < participants.length; pi++) {
      var p = participants[pi];
      p.x = padX + boxW / 2 + pi * colW;

      svg.appendChild(svgEl("line", {
        x1: p.x, y1: topY + boxH, x2: p.x, y2: bodyEnd,
        stroke: "var(--slide-fg-muted, #9ea4b3)",
        "stroke-dasharray": "5 4",
        "stroke-width": "1.3"
      }));

      [topY, bodyEnd].forEach(function (by) {
        svg.appendChild(svgEl("rect", {
          x: p.x - boxW / 2, y: by, width: boxW, height: boxH, rx: 6,
          fill: "var(--slide-surface, #24262e)",
          stroke: "var(--slide-accent, #3584e4)",
          "stroke-width": "1.8"
        }));
        svg.appendChild(svgEl("text", {
          x: p.x, y: by + 23,
          "text-anchor": "middle",
          fill: "var(--slide-fg, #f5f6fa)",
          "font-size": "13.5",
          "font-weight": "600"
        }, p.label));
      });
    }

    for (var ei = 0; ei < events.length; ei++) {
      var ev = events[ei];
      var y = bodyStart + ei * rowH + 18;
      if (ev.kind === "note") {
        var nx = (ev.from.x + ev.to.x) / 2;
        if (ev.pos === "right of") nx = ev.from.x + 76;
        else if (ev.pos === "left of") nx = ev.from.x - 76;
        var nw = Math.max(90, ev.text.length * 7.2 + 20);
        svg.appendChild(svgEl("rect", {
          x: nx - nw / 2, y: y - 16, width: nw, height: 28, rx: 4,
          fill: "var(--code-bg, #121317)",
          stroke: "var(--slide-accent, #3584e4)",
          "stroke-width": "1.2"
        }));
        svg.appendChild(svgEl("text", {
          x: nx, y: y + 2,
          "text-anchor": "middle",
          fill: "var(--slide-fg, #f5f6fa)",
          "font-size": "12"
        }, ev.text));
      } else {
        var x1 = ev.from.x;
        var x2 = ev.to.x;
        if (x1 === x2) {
          var loopD = "M " + x1 + " " + (y - 6) + " L " + (x1 + 42) + " " + (y - 6) + " L " + (x1 + 42) + " " + (y + 14) + " L " + x1 + " " + (y + 14);
          var lpAttrs = {
            d: loopD, fill: "none",
            stroke: "var(--slide-accent, #3584e4)", "stroke-width": "1.8",
            "marker-end": "url(#" + prefixId + "-arrow)"
          };
          if (ev.dashed) lpAttrs["stroke-dasharray"] = "5 4";
          svg.appendChild(svgEl("path", lpAttrs));
          svg.appendChild(svgEl("text", {
            x: x1 + 48, y: y + 7,
            fill: "var(--slide-fg, #f5f6fa)", "font-size": "12.5"
          }, ev.text));
        } else {
          var lnAttrs = {
            x1: x1, y1: y, x2: x2, y2: y,
            stroke: "var(--slide-accent, #3584e4)", "stroke-width": "1.8",
            "marker-end": "url(#" + prefixId + (ev.open ? "-open-arrow)" : "-arrow)")
          };
          if (ev.dashed) lnAttrs["stroke-dasharray"] = "5 4";
          svg.appendChild(svgEl("line", lnAttrs));
          svg.appendChild(svgEl("text", {
            x: (x1 + x2) / 2, y: y - 7,
            "text-anchor": "middle",
            fill: "var(--slide-fg, #f5f6fa)", "font-size": "12.5"
          }, ev.text));
        }
      }
    }

    return svg;
  }

  function renderStateDiagram(lines, prefixId) {
    // Translate stateDiagram transitions into flowchart edges
    var flowLines = ["flowchart TD"];
    for (var i = 1; i < lines.length; i++) {
      var line = lines[i].trim();
      if (!line || line.startsWith("%%")) continue;
      if (/^direction\s+/i.test(line)) { flowLines.push(line); continue; }
      var sm = /^state\s+"([^"]+)"\s+as\s+([A-Za-z0-9_.-]+)$/i.exec(line);
      if (sm) {
        flowLines.push(sm[2] + "(" + sm[1] + ")");
        continue;
      }
      var tm = /^(\[\*\]|[A-Za-z0-9_.-]+)\s*-->\s*(\[\*\]|[A-Za-z0-9_.-]+)(?:\s*:\s*(.*))?$/.exec(line);
      if (tm) {
        var fromId = tm[1] === "[*]" ? "[*]" : tm[1] + "(" + tm[1] + ")";
        var toId = tm[2] === "[*]" ? "[*]" : tm[2] + "(" + tm[2] + ")";
        var lbl = tm[3] ? ("|" + tm[3].trim() + "|") : "";
        flowLines.push(fromId + " -->" + lbl + " " + toId);
      }
    }
    return renderFlowchart(flowLines, "TD", prefixId);
  }

  function renderClassDiagram(lines, prefixId) {
    var classes = {};
    var order = [];
    var relations = [];
    var curClass = null;

    function getClass(name) {
      if (!classes[name]) {
        classes[name] = { name: name, members: [] };
        order.push(name);
      }
      return classes[name];
    }

    for (var i = 1; i < lines.length; i++) {
      var line = lines[i].trim();
      if (!line || line.startsWith("%%")) continue;
      if (curClass) {
        if (line === "}") { curClass = null; continue; }
        curClass.members.push(line);
        continue;
      }
      var cm = /^class\s+([A-Za-z0-9_]+)\s*\{?$/.exec(line);
      if (cm) {
        var c = getClass(cm[1]);
        if (line.endsWith("{")) curClass = c;
        continue;
      }
      var mem = /^([A-Za-z0-9_]+)\s*:\s*(.+)$/.exec(line);
      if (mem && !/(<\|--|--\|>|\*--|o--|-->|\.\.>)/.test(line)) {
        getClass(mem[1]).members.push(mem[2].trim());
        continue;
      }
      var rel = /^([A-Za-z0-9_]+)\s*(<\|--|--\|>|\*--|o--|-->|\.\.>|--)\s*([A-Za-z0-9_]+)(?:\s*:\s*(.*))?$/.exec(line);
      if (rel) {
        getClass(rel[1]);
        getClass(rel[3]);
        relations.push({ from: rel[1], op: rel[2], to: rel[3], label: rel[4] ? rel[4].trim() : "" });
      }
    }

    if (order.length === 0) return null;

    var cols = Math.min(3, order.length);
    var gapX = 54, gapY = 54, pad = 32;
    var boxes = [];
    for (var ci = 0; ci < order.length; ci++) {
      var cls = classes[order[ci]];
      var maxLen = cls.name.length + 4;
      for (var mi = 0; mi < cls.members.length; mi++) {
        if (cls.members[mi].length > maxLen) maxLen = cls.members[mi].length;
      }
      var bw = Math.min(240, Math.max(130, maxLen * 7.8 + 24));
      var bh = 36 + Math.max(1, cls.members.length) * 20 + 12;
      boxes.push({ cls: cls, w: bw, h: bh });
    }

    var maxW = 160, maxH = 80;
    for (var bi = 0; bi < boxes.length; bi++) {
      if (boxes[bi].w > maxW) maxW = boxes[bi].w;
      if (boxes[bi].h > maxH) maxH = boxes[bi].h;
    }

    var rows = Math.ceil(order.length / cols);
    var svgW = pad * 2 + cols * maxW + (cols - 1) * gapX;
    var svgH = pad * 2 + rows * maxH + (rows - 1) * gapY;
    var svg = createSvgRoot(svgW, svgH, prefixId);

    var posMap = {};
    for (var idx = 0; idx < boxes.length; idx++) {
      var col = idx % cols;
      var row = Math.floor(idx / cols);
      var b = boxes[idx];
      b.x = pad + col * (maxW + gapX) + (maxW - b.w) / 2;
      b.y = pad + row * (maxH + gapY);
      b.cx = b.x + b.w / 2;
      b.cy = b.y + b.h / 2;
      posMap[b.cls.name] = b;
    }

    for (var ri = 0; ri < relations.length; ri++) {
      var r = relations[ri];
      var s = posMap[r.from], d = posMap[r.to];
      if (!s || !d) continue;
      svg.appendChild(svgEl("line", {
        x1: s.cx, y1: s.cy, x2: d.cx, y2: d.cy,
        stroke: "var(--slide-accent, #3584e4)",
        "stroke-width": "1.6",
        "stroke-dasharray": r.op.indexOf("..") >= 0 ? "5 4" : null,
        "marker-end": "url(#" + prefixId + "-arrow)"
      }));
      if (r.label) {
        svg.appendChild(svgEl("text", {
          x: (s.cx + d.cx) / 2, y: (s.cy + d.cy) / 2 - 6,
          "text-anchor": "middle",
          fill: "var(--slide-fg-muted, #9ea4b3)", "font-size": "11"
        }, r.label));
      }
    }

    for (var k = 0; k < boxes.length; k++) {
      var bx = boxes[k];
      svg.appendChild(svgEl("rect", {
        x: bx.x, y: bx.y, width: bx.w, height: bx.h, rx: 6,
        fill: "var(--slide-surface, #24262e)",
        stroke: "var(--slide-accent, #3584e4)",
        "stroke-width": "1.8"
      }));
      svg.appendChild(svgEl("line", {
        x1: bx.x, y1: bx.y + 32, x2: bx.x + bx.w, y2: bx.y + 32,
        stroke: "var(--slide-accent, #3584e4)", "stroke-width": "1.2"
      }));
      svg.appendChild(svgEl("text", {
        x: bx.cx, y: bx.y + 21,
        "text-anchor": "middle",
        fill: "var(--slide-fg, #f5f6fa)",
        "font-size": "13.5", "font-weight": "700"
      }, bx.cls.name));
      for (var mj = 0; mj < bx.cls.members.length; mj++) {
        svg.appendChild(svgEl("text", {
          x: bx.x + 12, y: bx.y + 52 + mj * 20,
          fill: "var(--slide-fg-muted, #9ea4b3)",
          "font-size": "12"
        }, bx.cls.members[mj]));
      }
    }
    return svg;
  }

  function renderFallbackCard(lines, prefixId) {
    var shown = lines.slice(0, 8);
    var svgW = 480;
    var svgH = 44 + shown.length * 22 + 16;
    var svg = createSvgRoot(svgW, svgH, prefixId);
    svg.appendChild(svgEl("rect", {
      x: 2, y: 2, width: svgW - 4, height: svgH - 4, rx: 8,
      fill: "var(--slide-surface, #24262e)",
      stroke: "var(--slide-accent, #3584e4)", "stroke-width": "1.6"
    }));
    svg.appendChild(svgEl("text", {
      x: 16, y: 26, fill: "var(--slide-accent, #3584e4)",
      "font-size": "13", "font-weight": "700"
    }, "Mermaid Diagram"));
    for (var i = 0; i < shown.length; i++) {
      svg.appendChild(svgEl("text", {
        x: 16, y: 50 + i * 22, fill: "var(--slide-fg, #f5f6fa)",
        "font-size": "12", "font-family": "monospace"
      }, shown[i]));
    }
    return svg;
  }

  var diagramCounter = 0;

  function renderDiagramSource(src) {
    var lines = src.replace(/\r\n/g, "\n").split("\n").filter(function (l) { return l.trim().length > 0; });
    if (lines.length === 0) return null;
    var header = lines[0].trim();
    var prefixId = "bmmd-" + (++diagramCounter);

    var svg = null;
    var flowMatch = /^(?:flowchart|graph)\s*(TD|TB|LR|RL|BT)?/i.exec(header);
    if (flowMatch) {
      svg = renderFlowchart(lines, (flowMatch[1] || "TD").toUpperCase(), prefixId);
    } else if (/^sequenceDiagram\b/i.test(header)) {
      svg = renderSequence(lines, prefixId);
    } else if (/^stateDiagram(?:-v2)?\b/i.test(header)) {
      svg = renderStateDiagram(lines, prefixId);
    } else if (/^classDiagram\b/i.test(header)) {
      svg = renderClassDiagram(lines, prefixId);
    }
    return svg || renderFallbackCard(lines, prefixId);
  }

  function renderMermaid(root) {
    var scope = root || document;
    var blocks = scope.querySelectorAll("pre.mermaid, pre > code.language-mermaid");
    for (var i = 0; i < blocks.length; i++) {
      var el = blocks[i];
      var host = (el.tagName === "CODE" && el.parentElement && el.parentElement.tagName === "PRE") ? el.parentElement : el;
      if (host.getAttribute("data-mermaid-rendered") === "1") continue;
      var src = el.textContent || "";
      var svg = renderDiagramSource(src);
      if (!svg) continue;
      var wrapper = document.createElement("div");
      wrapper.className = "belfalas-mermaid-diagram";
      wrapper.setAttribute("data-mermaid-rendered", "1");
      wrapper.appendChild(svg);
      host.parentNode.replaceChild(wrapper, host);
    }
  }

  window.belfalasRenderMermaid = renderMermaid;

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", function () { renderMermaid(document); });
  } else {
    renderMermaid(document);
  }
})();
