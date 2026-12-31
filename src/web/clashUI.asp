<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
<meta http-equiv="X-UA-Compatible" content="IE=Edge"/>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<meta HTTP-EQUIV="Pragma" CONTENT="no-cache">
<meta HTTP-EQUIV="Expires" CONTENT="-1">
<link rel="shortcut icon" href="images/favicon.png">
<link rel="icon" href="images/favicon.png">
<title>Clash 订阅导入</title>
<link rel="stylesheet" type="text/css" href="index_style.css">
<link rel="stylesheet" type="text/css" href="form_style.css">
<script language="JavaScript" type="text/javascript" src="/js/jquery.js"></script>
<script language="JavaScript" type="text/javascript" src="/state.js"></script>
<script language="JavaScript" type="text/javascript" src="/general.js"></script>
<script language="JavaScript" type="text/javascript" src="/popup.js"></script>
<script language="JavaScript" type="text/javascript" src="/help.js"></script>
<style>
.clashbox{padding:10px 14px;color:#FFFFFF;font-size:14px;font-family:Verdana,Arial,Helvetica,sans-serif}
.clashbox label{display:block;margin:16px 0 6px;color:#FFFFFF}
.clashbox input[type=text],.clashbox textarea{width:96%;background:#576D73;color:#FFFFFF;border:1px solid #222;border-radius:3px;padding:8px;font-size:14px}
.clashbox textarea{height:110px;font-family:monospace;font-size:12px}
.clashbox button{background:linear-gradient(to bottom,#5A7A8A,#3E5A6B);color:#FFFFFF;border:1px solid #222;border-radius:4px;padding:8px 20px;font-size:14px;cursor:pointer;margin-top:10px}
.clashbox button:hover{background:linear-gradient(to bottom,#6B8FA3,#4A6B7D)}
.clashbox button.ghost{background:linear-gradient(to bottom,#5A7A8A,#3E5A6B)}
.clashbox a{color:#FFCC00}
#msg{margin-top:12px;white-space:pre-wrap}
.ok{color:#7CFC00}.err{color:#FF6666}
</style>
<script>
function initial(){ show_menu(); }
</script>
</head>
<body onload="initial();" onunLoad="return unload_body();" class="bg">
<div id="TopBanner"></div>
<div id="Loading" class="popup_bg"></div>
<iframe name="hidden_frame" id="hidden_frame" src="" width="0" height="0" frameborder="0"></iframe>
<form method="post" name="form" id="ruleForm" action="/start_apply.htm" target="hidden_frame">
<table class="content" align="center" cellpadding="0" cellspacing="0">
<tr>
<td width="17">&nbsp;</td>
<td valign="top" width="202">
<div id="mainMenu"></div>
<div id="subMenu"></div></td>
<td valign="top">
<div id="tabMenu" class="submenuBlock"></div>
<table width="98%" border="0" align="left" cellpadding="0" cellspacing="0">
<tr>
<td valign="top">
<table width="760px" border="0" cellpadding="4" cellspacing="0" bordercolor="#6b8fa3" class="FormTitle" id="FormTitle">
<tbody>
<tr bgcolor="#4D595D">
<td valign="top">
<div>&nbsp;</div>
<div class="formfonttitle">VPN - Clash</div>
<div style="margin:10px 0 10px 5px;" class="splitLine"></div>
<div class="clashbox">
<table width="100%" border="1" align="center" cellpadding="4" cellspacing="0" bordercolor="#6b8fa3" class="FormTable">
<thead><tr><td colspan="2">Clash 设置</td></tr></thead>
<tr><th width="35%">状态</th><td><span id="status">检测中…</span></td></tr>
<tr><th>启用 Clash</th><td>
<input type="radio" name="clash_on" id="on_yes" onclick="serviceAction('restart_clashstart')"> 是
<input type="radio" name="clash_on" id="on_no" onclick="serviceAction('restart_clashstop')"> 否
</td></tr>
<tr><th>访客网络出口</th><td>
<select id="guestmode" class="input_option" onchange="guestModeChange()">
<option value="off">不开启（纯访客网络）</option>
<option value="direct">主路由 Clash 直连</option>
<option value="custom">旁路由代理（自定义 IP）</option>
</select>
<input type="text" id="guestgw" class="input_32_table" value="192.168.5.8" style="width:130px">
<input type="button" class="button_gen" onclick="guestOn()" value="应用">
&nbsp;<span id="guestcur" style="color:#FFCC00"></span>
</td></tr>
<tr><th>运行模式</th><td>
<select id="mode" onchange="setMode(this.value)" class="input_option">
<option value="rule">规则（分流）</option>
<option value="global">全局（全部走节点）</option>
<option value="direct">直连（全部不走节点）</option>
</select>
</td></tr>
<tr><th>服务操作</th><td>
<input type="button" class="button_gen" onclick="serviceAction('restart_clash')" value="重启">
<input type="button" class="button_gen" onclick="serviceAction('restart_clashstop')" value="停止">
<input type="button" class="button_gen" onclick="serviceAction('restart_clashstart')" value="启动">
<input type="button" class="button_gen" onclick="if(confirm('清除当前配置和节点？服务会停止，之后重新导入即可。'))serviceAction('restart_clashclear')" value="清除配置">
<input type="button" class="button_gen" onclick="if(confirm('检查并更新到最新版本？配置和节点会保留。'))serviceAction('restart_clashupdate')" value="检查更新">
&nbsp;<a id="zash" href="#" target="_blank">打开 zashboard 面板</a>
</td></tr>
<tr><th>使用说明</th><td>导入订阅后，设备代理填本机 IP，端口 7890。</td></tr>
<tr><th>订阅链接</th><td>
<input type="text" id="suburl" class="input_32_table" placeholder="https://…" style="width:70%">
<input type="button" class="button_gen" onclick="importUrl()" value="导入订阅">
</td></tr>
<tr><th>YAML 文件</th><td>
<input type="file" id="yamlfile" accept=".yaml,.yml">
</td></tr>
<tr><th>粘贴 YAML 内容</th><td>
<textarea id="yamltext" placeholder="proxies:" style="width:96%;height:110px;background:#576D73;color:#FFF;border:1px solid #222"></textarea>
<br><input type="button" class="button_gen" onclick="importYaml()" value="导入 YAML">
</td></tr>
</table>
<div id="msg"></div>
</div>
</td>
</tr>
</tbody>
</table>
</td>
</tr>
</table>
</td>
</tr>
</table>
<div id="footer"></div>
</form>
<form method="post" action="/start_apply.htm" id="applyform" target="hidden_frame" style="display:none">
<input type="hidden" name="current_page" value="user1.asp">
<input type="hidden" name="next_page" value="user1.asp">
<input type="hidden" name="modified" value="0">
<input type="hidden" name="action_mode" value="apply">
<input type="hidden" name="action_script" id="action_script" value="">
<input type="hidden" name="amng_custom" id="amng_custom" value="">
<input type="hidden" name="action_wait" value="5">
</form>
<script>
var API = 'http://' + location.hostname + ':9090';
document.getElementById('zash').href = API + '/ui/zashboard/';

function msg(text, ok) {
  var m = document.getElementById('msg');
  m.textContent = text;
  m.className = ok ? 'ok' : 'err';
}

function submitAction(script, custom) {
  document.getElementById('action_script').value = script;
  document.getElementById('amng_custom').value = custom || '{}';
  document.getElementById('applyform').submit();
  msg('已提交，3 秒后刷新状态…', true);
  setTimeout(function(){ location.reload(); }, 3000);
}

function serviceAction(script) { submitAction(script, ''); }
function guestModeChange() {
  document.getElementById('guestgw').style.display =
    document.getElementById('guestmode').value === 'custom' ? '' : 'none';
}
function guestOn() {
  var mode = document.getElementById('guestmode').value;
  if (mode === 'off' || mode === 'direct') { localStorage.setItem('clash_guest_mode', mode); serviceAction('restart_clashguestoff'); return; }
  var gw = document.getElementById('guestgw').value.trim();
  if (!/^192\.168\.\d+\.\d+$/.test(gw)) { msg('请输入旁路由 IP，如 192.168.5.8', false); return; }
  document.getElementById('guestgw').value = gw;
  localStorage.setItem('clash_guest_gw', gw); localStorage.setItem('clash_guest_mode','custom');
  submitAction('restart_clashgueston', JSON.stringify({clash_guest_gw: gw}));
}
(function(){ var cs = {}; try { cs = <% get_custom_settings(); %>; } catch(e) {}
  var gw = cs.clash_guest_gw || '';
  var m = cs.clash_guest_mode || (gw ? 'custom' : 'off');
  if (gw) document.getElementById('guestgw').value = gw;
  document.getElementById('guestmode').value = m;
  document.getElementById('guestcur').textContent = '当前：' + (m==='custom' ? '旁路由代理 ' + gw : m==='direct' ? '主路由 Clash 直连' : '不开启（纯访客网络）');
  guestModeChange(); })();

function importUrl() {
  var url = document.getElementById('suburl').value.trim();
  if (!/^https?:\/\//.test(url)) { msg('请粘贴以 http:// 或 https:// 开头的订阅链接', false); return; }
  msg('正在导入订阅，页面会刷新…', true);
  submitAction('restart_clashimporturl', JSON.stringify({clash_import_url: url}));
}

function importYaml() {
  var file = document.getElementById('yamlfile').files[0];
  if (file) {
    var reader = new FileReader();
    reader.onload = function() { sendYaml(reader.result); };
    reader.readAsText(file);
  } else {
    var text = document.getElementById('yamltext').value.trim();
    if (!text) { msg('请选择 YAML 文件，或粘贴 YAML 内容', false); return; }
    sendYaml(text);
  }
}

// custom_settings 单值有限，YAML 分片存 clash_yaml_0..N-1，后端拼回。
function sendYaml(text) {
  if (!/^(proxies|proxy-providers):/m.test(text)) {
    msg('不是有效的 Clash 配置：缺少 proxies 或 proxy-providers', false); return;
  }
  var b64 = btoa(unescape(encodeURIComponent(text)));
  var size = 1500, chunks = [];
  for (var i = 0; i < b64.length; i += size) chunks.push(b64.slice(i, i + size));
  if (chunks.length > 40) { msg('YAML 太大（超过约 45KB），请改用订阅链接导入', false); return; }
  var obj = {clash_yaml_chunks: String(chunks.length)};
  chunks.forEach(function(c, i) { obj['clash_yaml_' + i] = c; });
  var custom = JSON.stringify(obj);
  msg('正在导入 YAML，页面会刷新…', true);
  submitAction('restart_clashimportyaml', custom);
}

// 状态 + 节点数 + 默认选第一个真实节点
function refreshStatus() {
  fetch(API + '/proxies').then(function(r) { return r.json(); }).then(function(data) {
    var proxies = data.proxies || {}, nodes = 0;
    Object.keys(proxies).forEach(function(k) {
      if (proxies[k].type !== 'Selector' && proxies[k].type !== 'URLTest' &&
          proxies[k].type !== 'Fallback' && proxies[k].type !== 'LoadBalance')
        nodes++;
    });
    document.getElementById('status').textContent =
      '状态：运行中 · 节点 ' + nodes + ' 个 · 代理 ' + location.hostname + ':7890';
    document.getElementById('on_yes').checked = true;
    selectFirstNodes(proxies);
  }).catch(function() {
    document.getElementById('status').textContent = '状态：未运行（导入订阅后自动启动）';
    document.getElementById('on_no').checked = true;
  });
}

function selectFirstNodes(proxies) {
  Object.keys(proxies).forEach(function(name) {
    var g = proxies[name];
    if (g.type !== 'Selector' || !g.all) return;
    if (g.now && g.now !== 'DIRECT' && g.now !== 'REJECT') return;
    var first = g.all.filter(function(n) { return n !== 'DIRECT' && n !== 'REJECT'; })[0];
    if (!first) return;
    fetch(API + '/proxies/' + encodeURIComponent(name), {
      method: 'PUT',
      headers: {'Content-Type': 'application/json'},
      body: JSON.stringify({name: first})
    }).catch(function(){});
  });
}

function setMode(m){
  fetch(API + '/configs', {method:'PATCH', headers:{'Content-Type':'application/json'}, body: JSON.stringify({mode:m})})
    .then(function(){ msg('模式已切换：' + m, true); })
    .catch(function(){ msg('模式切换失败，服务未运行？', false); });
}
refreshStatus();
fetch(API + '/configs').then(function(r){return r.json()}).then(function(c){
  if(c.mode) document.getElementById('mode').value = c.mode;
}).catch(function(){});
</script>
</body>
</html>
