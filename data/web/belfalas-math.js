/* Copyright (c) 2026 Belfalas Contributors
 * SPDX-License-Identifier: GPL-3.0-or-later */
(function () {
  "use strict";

  var SYMBOLS = {
    alpha: "\u03B1", beta: "\u03B2", gamma: "\u03B3", delta: "\u03B4",
    epsilon: "\u03B5", varepsilon: "\u03B5", zeta: "\u03B6", eta: "\u03B7",
    theta: "\u03B8", vartheta: "\u03D1", iota: "\u03B9", kappa: "\u03BA",
    lambda: "\u03BB", mu: "\u03BC", nu: "\u03BD", xi: "\u03BE",
    pi: "\u03C0", varpi: "\u03D6", rho: "\u03C1", varrho: "\u03F1",
    sigma: "\u03C3", varsigma: "\u03C2", tau: "\u03C4", upsilon: "\u03C5",
    phi: "\u03C6", varphi: "\u03D5", chi: "\u03C7", psi: "\u03C8", omega: "\u03C9",
    Gamma: "\u0393", Delta: "\u0394", Theta: "\u0398", Lambda: "\u039B",
    Xi: "\u039E", Pi: "\u03A0", Sigma: "\u03A3", Upsilon: "\u03A5",
    Phi: "\u03A6", Psi: "\u03A8", Omega: "\u03A9",
    times: "\u00D7", div: "\u00F7", pm: "\u00B1", mp: "\u2213",
    cdot: "\u00B7", ast: "\u2217", star: "\u22C6", circ: "\u2218", bullet: "\u2022",
    leq: "\u2264", le: "\u2264", geq: "\u2265", ge: "\u2265",
    neq: "\u2260", ne: "\u2260", approx: "\u2248", equiv: "\u2261",
    sim: "\u223C", simeq: "\u2243", cong: "\u2245", propto: "\u221D",
    ll: "\u226A", gg: "\u226B",
    infty: "\u221E", partial: "\u2202", nabla: "\u2207",
    forall: "\u2200", exists: "\u2203", nexists: "\u2204",
    in: "\u2208", notin: "\u2209", ni: "\u220B",
    subset: "\u2282", supset: "\u2283", subseteq: "\u2286", supseteq: "\u2287",
    cup: "\u222A", cap: "\u2229", emptyset: "\u2205", varnothing: "\u2205",
    land: "\u2227", wedge: "\u2227", lor: "\u2228", vee: "\u2228",
    lnot: "\u00AC", neg: "\u00AC",
    to: "\u2192", rightarrow: "\u2192", leftarrow: "\u2190", gets: "\u2190",
    leftrightarrow: "\u2194", Rightarrow: "\u21D2", Leftarrow: "\u21D0",
    Leftrightarrow: "\u21D4", iff: "\u21D4", implies: "\u27F9", impliedby: "\u27F8",
    mapsto: "\u21A6", uparrow: "\u2191", downarrow: "\u2193",
    dots: "\u2026", ldots: "\u2026", cdots: "\u22EF", vdots: "\u22EE", ddots: "\u22F1",
    angle: "\u2220", perp: "\u22A5", parallel: "\u2225",
    hbar: "\u210F", ell: "\u2113", Re: "\u211C", Im: "\u2111", aleph: "\u2135",
    langle: "\u27E8", rangle: "\u27E9", lceil: "\u2308", rceil: "\u2309",
    lfloor: "\u230A", rfloor: "\u230B", degree: "\u00B0", prime: "\u2032",
    therefore: "\u2234", because: "\u2235", quad: "\u2003", qquad: "\u2003\u2003"
  };

  var BIG_OPS = {
    sum: "\u2211",
    prod: "\u220F",
    int: "\u222B",
    iint: "\u222C",
    iiint: "\u222D",
    oint: "\u222E",
    bigcup: "\u22C3",
    bigcap: "\u22C2",
    bigoplus: "\u2A01",
    bigotimes: "\u2A02",
    lim: "lim"
  };

  var OPERATORS = {
    "+": true, "-": true, "=": true, "<": true, ">": true,
    pm: true, mp: true, times: true, div: true, cdot: true,
    leq: true, le: true, geq: true, ge: true, neq: true, ne: true,
    approx: true, equiv: true, sim: true, simeq: true, cong: true, propto: true,
    to: true, rightarrow: true, leftarrow: true, leftrightarrow: true,
    Rightarrow: true, Leftarrow: true, Leftrightarrow: true, iff: true,
    implies: true, mapsto: true, in: true, notin: true, subset: true,
    subseteq: true, cup: true, cap: true, land: true, lor: true
  };

  var FUNCTIONS = {
    sin: true, cos: true, tan: true, cot: true, sec: true, csc: true,
    arcsin: true, arccos: true, arctan: true, sinh: true, cosh: true, tanh: true,
    log: true, ln: true, lg: true, exp: true, lim: true, limsup: true, liminf: true,
    max: true, min: true, sup: true, inf: true, arg: true, det: true, dim: true,
    ker: true, gcd: true, Pr: true, mod: true, bmod: true
  };

  var BLACKBOARD = {
    R: "\u211D", N: "\u2115", Z: "\u2124", Q: "\u211A",
    C: "\u2102", E: "\uD835\uDD3C", P: "\u2119", H: "\u210D"
  };

  function el(tag, cls, text) {
    var node = document.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  function skipWs(s, pos) {
    while (pos < s.length && (s[pos] === " " || s[pos] === "\t" || s[pos] === "\n" || s[pos] === "\r")) {
      pos++;
    }
    return pos;
  }

  function readBraced(s, pos) {
    pos = skipWs(s, pos);
    if (pos >= s.length) return { value: "", next: pos };
    if (s[pos] !== "{") {
      if (s[pos] === "\\") {
        var j = pos + 1;
        while (j < s.length && /[a-zA-Z]/.test(s[j])) j++;
        if (j === pos + 1 && j < s.length) j++;
        return { value: s.slice(pos, j), next: j };
      }
      return { value: s[pos], next: pos + 1 };
    }
    var depth = 1;
    var i = pos + 1;
    var start = i;
    while (i < s.length && depth > 0) {
      if (s[i] === "\\" && i + 1 < s.length) {
        i += 2;
        continue;
      }
      if (s[i] === "{") depth++;
      else if (s[i] === "}") depth--;
      if (depth > 0) i++;
    }
    var val = s.slice(start, i);
    if (i < s.length && s[i] === "}") i++;
    return { value: val, next: i };
  }

  function readBracketed(s, pos) {
    pos = skipWs(s, pos);
    if (pos >= s.length || s[pos] !== "[") return null;
    var depth = 1;
    var i = pos + 1;
    var start = i;
    while (i < s.length && depth > 0) {
      if (s[i] === "\\" && i + 1 < s.length) { i += 2; continue; }
      if (s[i] === "[") depth++;
      else if (s[i] === "]") depth--;
      if (depth > 0) i++;
    }
    var val = s.slice(start, i);
    if (i < s.length && s[i] === "]") i++;
    return { value: val, next: i };
  }

  function readSubSup(s, pos) {
    var sub = null;
    var sup = null;
    var cur = pos;
    for (var k = 0; k < 2; k++) {
      var p = skipWs(s, cur);
      if (p < s.length && s[p] === "_" && sub === null) {
        var r1 = readBraced(s, p + 1);
        sub = r1.value;
        cur = r1.next;
      } else if (p < s.length && s[p] === "^" && sup === null) {
        var r2 = readBraced(s, p + 1);
        sup = r2.value;
        cur = r2.next;
      } else {
        break;
      }
    }
    return { sub: sub, sup: sup, next: cur };
  }

  function splitEnvRows(body) {
    var rows = [];
    var curRow = [];
    var buf = "";
    var braceDepth = 0;
    for (var i = 0; i < body.length; i++) {
      var ch = body[i];
      if (ch === "{") braceDepth++;
      else if (ch === "}" && braceDepth > 0) braceDepth--;
      if (braceDepth === 0 && ch === "\\" && i + 1 < body.length && body[i + 1] === "\\") {
        curRow.push(buf.trim());
        rows.push(curRow);
        curRow = [];
        buf = "";
        i++;
        continue;
      }
      if (braceDepth === 0 && ch === "&") {
        curRow.push(buf.trim());
        buf = "";
        continue;
      }
      buf += ch;
    }
    if (buf.trim().length > 0 || curRow.length > 0) {
      curRow.push(buf.trim());
      rows.push(curRow);
    }
    return rows;
  }

  function renderEnv(envName, body) {
    var rows = splitEnvRows(body);
    var delims = {
      pmatrix: ["(", ")"],
      bmatrix: ["[", "]"],
      Bmatrix: ["{", "}"],
      vmatrix: ["|", "|"],
      Vmatrix: ["\u2016", "\u2016"],
      cases: ["{", ""],
      matrix: ["", ""],
      aligned: ["", ""],
      gathered: ["", ""],
      array: ["", ""]
    }[envName] || ["", ""];

    var wrap = el("span", "bm-matrix");
    if (delims[0]) wrap.appendChild(el("span", "bm-matrix-delim", delims[0]));

    var maxCols = 1;
    for (var r = 0; r < rows.length; r++) {
      if (rows[r].length > maxCols) maxCols = rows[r].length;
    }
    var grid = el("span", "bm-matrix-grid");
    grid.style.gridTemplateColumns = "repeat(" + maxCols + ", auto)";
    if (envName === "cases" || envName === "aligned") {
      grid.style.textAlign = "left";
    }
    for (var ri = 0; ri < rows.length; ri++) {
      for (var ci = 0; ci < maxCols; ci++) {
        var cell = el("span", "bm-matrix-cell");
        if (ci < rows[ri].length && rows[ri][ci].length > 0) {
          cell.appendChild(parseTexToNode(rows[ri][ci], false));
        }
        grid.appendChild(cell);
      }
    }
    wrap.appendChild(grid);
    if (delims[1]) wrap.appendChild(el("span", "bm-matrix-delim", delims[1]));
    return wrap;
  }

  function attachScripts(baseNode, sub, sup) {
    if (sub === null && sup === null) return baseNode;
    var wrap = el("span", "bm-scripted");
    wrap.appendChild(baseNode);
    if (sub !== null && sup !== null) {
      var stack = el("span", "bm-supsub");
      var supEl = el("span", "bm-sup-stacked");
      supEl.appendChild(parseTexToNode(sup, false));
      var subEl = el("span", "bm-sub-stacked");
      subEl.appendChild(parseTexToNode(sub, false));
      stack.appendChild(supEl);
      stack.appendChild(subEl);
      wrap.appendChild(stack);
    } else if (sup !== null) {
      var supOnly = el("sup", "bm-sup");
      supOnly.appendChild(parseTexToNode(sup, false));
      wrap.appendChild(supOnly);
    } else {
      var subOnly = el("sub", "bm-sub");
      subOnly.appendChild(parseTexToNode(sub, false));
      wrap.appendChild(subOnly);
    }
    return wrap;
  }

  function parseTexToNode(tex, isDisplay) {
    var root = el("span", "bm-row");
    var i = 0;
    var n = tex.length;

    while (i < n) {
      var ch = tex[i];
      if (ch === " " || ch === "\t" || ch === "\n" || ch === "\r") {
        i++;
        continue;
      }

      if (ch === "\\") {
        if (i + 1 >= n) { i++; continue; }
        var nxt = tex[i + 1];
        if (nxt === "\\") {
          // Multi-line break
          var rest = tex.slice(i + 2);
          var container = el("span", "bm-multiline");
          var firstLine = el("span", "bm-row");
          while (root.firstChild) firstLine.appendChild(root.firstChild);
          container.appendChild(firstLine);
          container.appendChild(parseTexToNode(rest, isDisplay));
          return container;
        }
        if (nxt === "," || nxt === ";" || nxt === ":" || nxt === " ") {
          root.appendChild(el("span", "bm-space", "\u2009"));
          i += 2;
          continue;
        }
        if (nxt === "!") {
          i += 2;
          continue;
        }
        if ("{}%_&$#|".indexOf(nxt) >= 0) {
          root.appendChild(el("span", nxt === "|" ? "bm-op" : "bm-sym", nxt === "|" ? "\u2016" : nxt));
          i += 2;
          continue;
        }

        var j = i + 1;
        while (j < n && /[a-zA-Z]/.test(tex[j])) j++;
        var cmd = tex.slice(i + 1, j);
        i = j;

        if (cmd === "begin") {
          var envRes = readBraced(tex, i);
          var envName = envRes.value.trim();
          var endTag = "\\end{" + envName + "}";
          var endIdx = tex.indexOf(endTag, envRes.next);
          if (endIdx >= 0) {
            var envBody = tex.slice(envRes.next, endIdx);
            i = endIdx + endTag.length;
            root.appendChild(renderEnv(envName, envBody));
            continue;
          }
          i = envRes.next;
          continue;
        }

        if (cmd === "frac" || cmd === "dfrac" || cmd === "tfrac") {
          var numR = readBraced(tex, i);
          var denR = readBraced(tex, numR.next);
          i = denR.next;
          var fracEl = el("span", "bm-frac");
          var numEl = el("span", "bm-num");
          numEl.appendChild(parseTexToNode(numR.value, false));
          var denEl = el("span", "bm-den");
          denEl.appendChild(parseTexToNode(denR.value, false));
          fracEl.appendChild(numEl);
          fracEl.appendChild(denEl);
          var scrFrac = readSubSup(tex, i);
          i = scrFrac.next;
          root.appendChild(attachScripts(fracEl, scrFrac.sub, scrFrac.sup));
          continue;
        }

        if (cmd === "sqrt") {
          var optR = readBracketed(tex, i);
          var cur = optR ? optR.next : i;
          var argR = readBraced(tex, cur);
          i = argR.next;
          var sqrtEl = el("span", "bm-sqrt");
          if (optR) {
            var rootIdx = el("sup", "bm-sqrt-root");
            rootIdx.appendChild(parseTexToNode(optR.value, false));
            sqrtEl.appendChild(rootIdx);
          }
          sqrtEl.appendChild(el("span", "bm-sqrt-rad", "\u221A"));
          var bodyEl = el("span", "bm-sqrt-body");
          bodyEl.appendChild(parseTexToNode(argR.value, false));
          sqrtEl.appendChild(bodyEl);
          var scrSqrt = readSubSup(tex, i);
          i = scrSqrt.next;
          root.appendChild(attachScripts(sqrtEl, scrSqrt.sub, scrSqrt.sup));
          continue;
        }

        if (cmd === "vec" || cmd === "hat" || cmd === "bar" || cmd === "overline" || cmd === "tilde" || cmd === "dot" || cmd === "ddot") {
          var accArg = readBraced(tex, i);
          i = accArg.next;
          var accWrap = el("span", "bm-accent");
          if (cmd === "bar" || cmd === "overline") {
            var barInner = el("span", "bm-bar-line");
            barInner.appendChild(parseTexToNode(accArg.value, false));
            accWrap.appendChild(barInner);
          } else {
            var markChar = cmd === "vec" ? "\u2192"
              : cmd === "hat" ? "^"
              : cmd === "tilde" ? "~"
              : cmd === "ddot" ? "\u00A8"
              : "\u02D9";
            accWrap.appendChild(el("span", "bm-accent-mark", markChar));
            var baseAcc = el("span", "bm-accent-base");
            baseAcc.appendChild(parseTexToNode(accArg.value, false));
            accWrap.appendChild(baseAcc);
          }
          var scrAcc = readSubSup(tex, i);
          i = scrAcc.next;
          root.appendChild(attachScripts(accWrap, scrAcc.sub, scrAcc.sup));
          continue;
        }

        if (cmd === "mathrm" || cmd === "text" || cmd === "operatorname" || cmd === "textrm") {
          var rmArg = readBraced(tex, i);
          i = rmArg.next;
          var rmSpan = el("span", "bm-rm", cmd === "text" || cmd === "textrm" ? rmArg.value : rmArg.value);
          var scrRm = readSubSup(tex, i);
          i = scrRm.next;
          root.appendChild(attachScripts(rmSpan, scrRm.sub, scrRm.sup));
          continue;
        }

        if (cmd === "mathbf" || cmd === "boldsymbol" || cmd === "textbf") {
          var bfArg = readBraced(tex, i);
          i = bfArg.next;
          var bfSpan = el("span", "bm-bf");
          bfSpan.appendChild(parseTexToNode(bfArg.value, false));
          var scrBf = readSubSup(tex, i);
          i = scrBf.next;
          root.appendChild(attachScripts(bfSpan, scrBf.sub, scrBf.sup));
          continue;
        }

        if (cmd === "mathbb") {
          var bbArg = readBraced(tex, i);
          i = bbArg.next;
          var chKey = bbArg.value.trim();
          var bbNode = el("span", "bm-rm", BLACKBOARD[chKey] || chKey);
          var scrBb = readSubSup(tex, i);
          i = scrBb.next;
          root.appendChild(attachScripts(bbNode, scrBb.sub, scrBb.sup));
          continue;
        }

        if (cmd === "mathit" || cmd === "mathcal") {
          var itArg = readBraced(tex, i);
          i = itArg.next;
          var itNode = parseTexToNode(itArg.value, false);
          var scrIt = readSubSup(tex, i);
          i = scrIt.next;
          root.appendChild(attachScripts(itNode, scrIt.sub, scrIt.sup));
          continue;
        }

        if (cmd === "left" || cmd === "right") {
          i = skipWs(tex, i);
          if (i < n && tex[i] === ".") {
            i++;
          } else if (i < n && tex[i] === "\\") {
            var dj = i + 1;
            while (dj < n && /[a-zA-Z]/.test(tex[dj])) dj++;
            var dcmd = tex.slice(i + 1, dj);
            if (dcmd.length > 0) {
              root.appendChild(el("span", "bm-sym", SYMBOLS[dcmd] || dcmd));
              i = dj;
            } else if (i + 1 < n) {
              root.appendChild(el("span", "bm-sym", tex[i + 1]));
              i += 2;
            }
          } else if (i < n) {
            root.appendChild(el("span", "bm-sym", tex[i]));
            i++;
          }
          continue;
        }

        if (BIG_OPS[cmd]) {
          var opText = BIG_OPS[cmd];
          var scrOp = readSubSup(tex, i);
          i = scrOp.next;
          if (isDisplay && (scrOp.sub !== null || scrOp.sup !== null)) {
            var limWrap = el("span", "bm-limits");
            if (scrOp.sup !== null) {
              var lSup = el("span", "bm-limit-sup");
              lSup.appendChild(parseTexToNode(scrOp.sup, false));
              limWrap.appendChild(lSup);
            }
            limWrap.appendChild(el("span", cmd === "lim" ? "bm-func" : "bm-limit-core", opText));
            if (scrOp.sub !== null) {
              var lSub = el("span", "bm-limit-sub");
              lSub.appendChild(parseTexToNode(scrOp.sub, false));
              limWrap.appendChild(lSub);
            }
            root.appendChild(limWrap);
          } else {
            var core = el("span", cmd === "lim" ? "bm-func" : "bm-op", opText);
            root.appendChild(attachScripts(core, scrOp.sub, scrOp.sup));
          }
          continue;
        }

        if (FUNCTIONS[cmd]) {
          var fNode = el("span", "bm-func", cmd);
          var scrF = readSubSup(tex, i);
          i = scrF.next;
          root.appendChild(attachScripts(fNode, scrF.sub, scrF.sup));
          continue;
        }

        if (SYMBOLS[cmd]) {
          var symCls = OPERATORS[cmd] ? "bm-op" : "bm-sym";
          var sNode = el("span", symCls, SYMBOLS[cmd]);
          var scrS = readSubSup(tex, i);
          i = scrS.next;
          root.appendChild(attachScripts(sNode, scrS.sub, scrS.sup));
          continue;
        }

        var fallbackNode = el("span", "bm-rm", cmd);
        var scrFb = readSubSup(tex, i);
        i = scrFb.next;
        root.appendChild(attachScripts(fallbackNode, scrFb.sub, scrFb.sup));
        continue;
      }

      if (ch === "{") {
        var grp = readBraced(tex, i);
        i = grp.next;
        var grpNode = parseTexToNode(grp.value, isDisplay);
        var scrG = readSubSup(tex, i);
        i = scrG.next;
        root.appendChild(attachScripts(grpNode, scrG.sub, scrG.sup));
        continue;
      }

      if (ch === "^" || ch === "_") {
        var scrOrphan = readSubSup(tex, i);
        i = scrOrphan.next;
        root.appendChild(attachScripts(el("span", "bm-sym", ""), scrOrphan.sub, scrOrphan.sup));
        continue;
      }

      if (ch === "&") {
        root.appendChild(el("span", "bm-space", "\u2003"));
        i++;
        continue;
      }

      if (ch === "'" ) {
        var primes = "";
        while (i < n && tex[i] === "'") { primes += "\u2032"; i++; }
        var pNode = el("span", "bm-sym", primes);
        var scrP = readSubSup(tex, i);
        i = scrP.next;
        root.appendChild(attachScripts(pNode, scrP.sub, scrP.sup));
        continue;
      }

      var cls = OPERATORS[ch] ? "bm-op" : (/[0-9.,:;!?()\[\]]/.test(ch) ? "bm-rm" : "bm-var");
      var atom = el("span", cls, ch);
      i++;
      var scrA = readSubSup(tex, i);
      i = scrA.next;
      root.appendChild(attachScripts(atom, scrA.sub, scrA.sup));
    }

    return root;
  }

  function renderTexInto(container, tex, isDisplay) {
    if (typeof window.katex !== "undefined" && typeof window.katex.render === "function") {
      try {
        window.katex.render(tex, container, { displayMode: !!isDisplay, throwOnError: false });
        container.classList.add("belfalas-math-rendered");
        return;
      } catch (e) {
        // Fall back to built-in offline renderer
      }
    }
    var rendered = parseTexToNode(tex.trim(), !!isDisplay);
    while (container.firstChild) container.removeChild(container.firstChild);
    container.appendChild(rendered);
    container.classList.add("belfalas-math-rendered");
  }

  function scanRawTextNodes(root) {
    var walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
    var targets = [];
    var node;
    while ((node = walker.nextNode())) {
      if (!node.nodeValue || node.nodeValue.indexOf("$") < 0) continue;
      var p = node.parentElement;
      if (!p) continue;
      if (p.closest("pre, code, script, style, .belfalas-math-rendered, .belfalas-math-display, .belfalas-math-inline, .mermaid")) {
        continue;
      }
      targets.push(node);
    }

    var rx = /\$\$([\s\S]+?)\$\$|\$([^\s$][^$\n]*?[^\s$]|[^\s$])\$/g;
    for (var idx = 0; idx < targets.length; idx++) {
      var tn = targets[idx];
      var val = tn.nodeValue;
      rx.lastIndex = 0;
      var m;
      var last = 0;
      var frag = document.createDocumentFragment();
      var matched = false;
      while ((m = rx.exec(val)) !== null) {
        matched = true;
        if (m.index > last) {
          frag.appendChild(document.createTextNode(val.slice(last, m.index)));
        }
        var isDisplay = m[1] !== undefined;
        var tex = isDisplay ? m[1] : m[2];
        var host = el(isDisplay ? "div" : "span", isDisplay ? "belfalas-math-display" : "belfalas-math-inline");
        host.setAttribute("data-tex", tex);
        renderTexInto(host, tex, isDisplay);
        frag.appendChild(host);
        last = rx.lastIndex;
      }
      if (matched) {
        if (last < val.length) {
          frag.appendChild(document.createTextNode(val.slice(last)));
        }
        tn.parentNode.replaceChild(frag, tn);
      }
    }
  }

  function renderMath(root) {
    var scope = root || document;
    var nodes = scope.querySelectorAll(".belfalas-math-display[data-tex], .belfalas-math-inline[data-tex]");
    for (var i = 0; i < nodes.length; i++) {
      var node = nodes[i];
      if (node.classList.contains("belfalas-math-rendered")) continue;
      var tex = node.getAttribute("data-tex") || "";
      var isDisplay = node.classList.contains("belfalas-math-display");
      renderTexInto(node, tex, isDisplay);
    }
    scanRawTextNodes(scope === document ? document.body : scope);
  }

  window.belfalasRenderMath = renderMath;

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", function () { renderMath(document); });
  } else {
    renderMath(document);
  }
})();
