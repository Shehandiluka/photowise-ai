import Foundation

/// The page the computer sees. One file, nothing loaded from the internet.
enum BackupPage {
    static func html(language: String) -> String {
        template.replacingOccurrences(of: "__LANG__", with: language == "si" ? "si" : "en")
    }

    private static let template = #"""
<!doctype html><html lang="__LANG__"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>PhotoWise</title>
<link rel="icon" href="data:,">
<style>
:root{--bg:#EEF1F0;--card:#fff;--sunk:#E1E7E5;--ink:#11201D;--dim:#52635F;--keep:#0B6E58;--on:#fff;--line:#D3DBD8;--bad:#B3261B;--ring:#1FA988}
@media(prefers-color-scheme:dark){:root{--bg:#0C1211;--card:#161E1D;--sunk:#222C2A;--ink:#EAF1EF;--dim:#9DB0AB;--keep:#4CD0AD;--on:#0A1412;--line:#2B3634;--bad:#FF7466;--ring:#4CD0AD}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--ink);font:16px/1.45 system-ui,-apple-system,"Segoe UI","Nirmala UI","Noto Sans Sinhala","Iskoola Pota",sans-serif}
button,input{font:inherit;color:inherit}button{cursor:pointer;border:0;background:none}:focus-visible{outline:3px solid var(--ring);outline-offset:2px}
[hidden]{display:none!important}.dim{color:var(--dim)}.num{font-variant-numeric:tabular-nums}
#login{min-height:100vh;display:grid;place-items:center;padding:24px}#login form{width:min(400px,100%)}h1{font-size:30px;line-height:1.2;margin:0 0 8px;font-weight:700;text-wrap:balance}
#code{width:100%;margin:24px 0 8px;padding:14px;font-size:34px;letter-spacing:.35em;text-align:center;border:2px solid var(--line);border-radius:12px;background:var(--card)}
.go{background:var(--keep);color:var(--on);font-weight:650;border-radius:12px;padding:13px 20px}.go:disabled{opacity:.4;cursor:default}.wide{width:100%}
.err{color:var(--bad);min-height:1.5em;margin:4px 0 12px}
#app{display:grid;grid-template-columns:270px 1fr;min-height:100vh}
nav{padding:26px 16px;position:sticky;top:0;height:100vh;overflow:auto;border-right:1px solid var(--line)}nav h2{margin:0 10px 18px;font-size:20px}
.shelf{display:block;width:100%;text-align:left;padding:10px 12px;border-radius:12px}.shelf:hover{background:var(--sunk)}.shelf[aria-current=true]{background:var(--card)}
.shelf b{display:block;font-weight:600}.shelf span{font-size:14px;color:var(--dim)}
main{padding:22px 24px 130px;min-width:0}.bar{display:flex;flex-wrap:wrap;gap:8px 18px;align-items:center;margin-bottom:16px}.bar h1{font-size:26px;margin:0 auto 0 0}
.bar label{display:flex;gap:7px;align-items:center;font-size:15px}select{font:inherit;color:inherit;background:var(--card);border:1px solid var(--line);border-radius:9px;padding:6px 8px}
input[type=checkbox]{width:18px;height:18px;accent-color:var(--keep)}
.quiet{background:var(--sunk);border-radius:10px;padding:8px 14px;font-weight:600;font-size:15px}
#grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:10px}
.f{position:relative;padding:0;text-align:left;border-radius:8px}.f .p{display:block;aspect-ratio:1;border-radius:7px;overflow:hidden;background:var(--sunk);position:relative}
.f img{width:100%;height:100%;object-fit:cover;display:block}.f small{display:block;font-size:13px;padding:5px 2px 0;color:var(--dim)}.f small b{color:var(--ink);font-weight:600}
.f .t{position:absolute;left:7px;bottom:5px;color:#fff;font-size:12.5px;font-weight:600;text-shadow:0 1px 3px #000}.f .s{position:absolute;right:6px;bottom:6px;background:rgba(0,0,0,.62);color:#fff;font-size:11.5px;padding:1px 7px;border-radius:9px}
.f svg{position:absolute;inset:9px;width:calc(100% - 18px);height:calc(100% - 18px);opacity:0;transform:scale(1.15);transition:.15s}.f[aria-pressed=true] svg{opacity:1;transform:none}.f[aria-pressed=true] .p{box-shadow:0 0 0 3px var(--ring)}
@media(prefers-reduced-motion:reduce){.f svg{transition:none}}
#foot{position:fixed;left:270px;right:0;bottom:0;background:var(--card);border-top:1px solid var(--line);padding:14px 24px;display:flex;gap:16px;align-items:center;flex-wrap:wrap}#foot .m{flex:1;min-width:220px}
progress{width:100%;height:8px;accent-color:var(--keep);display:block;margin-top:6px}
#note{background:var(--card);border-radius:14px;padding:16px 18px;margin-bottom:16px}#note p{margin:4px 0}
@media(max-width:760px){#app{display:block}nav{position:static;height:auto;border:0;padding-bottom:0}#foot{left:0}main{padding:16px 16px 170px}#grid{grid-template-columns:repeat(auto-fill,minmax(105px,1fr))}}
</style></head><body>
<section id="login"><form><h1 data-t="hello"></h1><p class="dim" data-t="codeHelp"></p><input id="code" inputmode="numeric" autocomplete="off" maxlength="6" autofocus><p class="err" id="codeErr" role="alert"></p><button class="go wide" data-t="connect"></button></form></section>
<div id="app" hidden><nav><h2>PhotoWise</h2><div id="shelves"></div></nav>
<main><div class="bar"><h1 id="title"></h1><label id="minWrap"><span data-t="atLeast"></span><select id="min"><option value="0" data-t="any"></option><option value="1e8">100 MB</option><option value="5e8">500 MB</option><option value="1e9">1 GB</option></select></label>
<label><span data-t="order"></span><select id="order"><option value="big" data-t="biggest"></option><option value="new" data-t="newest"></option><option value="old" data-t="oldest"></option></select></label>
<label><input type="checkbox" id="unsent"><span data-t="onlyNew"></span></label><button class="quiet" id="all"></button></div>
<div id="note" hidden></div><div id="grid"></div><p id="empty" class="dim" hidden data-t="empty"></p><div id="more" style="height:1px"></div></main>
<div id="foot"><div class="m" aria-live="polite"><div id="state" class="num"></div><progress id="prog" max="1" value="0" hidden></progress></div><button class="quiet" id="clear" data-t="clear"></button><button class="go" id="copy"></button></div></div>
<script>
const T={en:{hello:"Copy photos and videos to this computer",codeHelp:"Type the six-digit code shown in PhotoWise on your iPhone.",connect:"Connect",large:"Large videos",videos:"All videos",photos:"Photos",screenshots:"Screenshots",marked:"Marked for deletion",all:"Everything",atLeast:"At least",any:"Any size",order:"Order",biggest:"Largest first",newest:"Newest first",oldest:"Oldest first",onlyNew:"Not copied yet",
selAll:n=>`Select all ${n}`,selNone:"Select none",empty:"Nothing here.",clear:"Clear",copy:"Copy to this computer",none:"Pick what you want to copy.",picked:(n,s)=>`${n} selected, ${s}`,items:(n,s)=>`${n} items, ${s}`,sent:"Copied",
busy:(a,b,s,t)=>b>1?`Part ${a} of ${b}: ${s} of ${t}`:`${s} of ${t}`,wait:"Your browser is starting the download…",multi:"If your browser asks whether this page may download several files, allow it.",
done:(n)=>`Sent ${n} items.`,check:"They are in your Downloads folder. Open the ZIP files and look at a few pictures before you delete anything from the phone.",missing:n=>`${n} items could not be read. A list is inside the ZIP. Check that the phone is online and copy them again.`,
failed:"The copy was interrupted. Keep PhotoWise open on the phone.",retry:"Try the rest again",lost:"The phone isn’t answering. Open PhotoWise on it and keep the backup screen open.",day:"en-GB",wrong:"That code is not right.",locked:"Too many wrong codes. Wait a minute."},
si:{hello:"Photos සහ videos මේ පරිගණකයට ගන්න",codeHelp:"iPhone එකේ PhotoWise පෙන්නන අංක හයේ code එක ගහන්න.",connect:"සම්බන්ධ වෙන්න",large:"ලොකු videos",videos:"සියලුම videos",photos:"Photos",screenshots:"Screenshots",marked:"මකන්න ලකුණු කළ ඒවා",all:"ඔක්කොම",atLeast:"අවම ප්‍රමාණය",any:"ඕනෑම",order:"පිළිවෙළ",biggest:"ලොකුම ඒවා මුලින්",newest:"අලුත්ම ඒවා මුලින්",oldest:"පරණම ඒවා මුලින්",onlyNew:"තාම copy නොකළ ඒවා",
selAll:n=>`${n}ම තෝරන්න`,selNone:"තේරීම අයින් කරන්න",empty:"මෙතන මොකුත් නැහැ.",clear:"අයින් කරන්න",copy:"පරිගණකයට copy කරන්න",none:"Copy කරන්න ඕන ඒවා තෝරන්න.",picked:(n,s)=>`${n}ක් තෝරලා, ${s}`,items:(n,s)=>`${n}ක්, ${s}`,sent:"Copy කළා",
busy:(a,b,s,t)=>b>1?`කොටස ${a}/${b}: ${t}න් ${s}`:`${t}න් ${s}`,wait:"Browser එක download එක පටන් ගන්නවා…",multi:"Files කිහිපයක් download කරන්න අවසර ඉල්ලුවොත් Allow කරන්න.",
done:(n)=>`${n}ක් යැව්වා.`,check:"ඒවා Downloads folder එකේ තියෙනවා. Phone එකෙන් මොනවා හරි මකන්න කලින් ZIP files ඇරලා pictures කිහිපයක් බලන්න.",missing:n=>`${n}ක් කියවන්න බැරි වුණා. ZIP එක ඇතුළේ විස්තරය තියෙනවා. Phone එක online ද බලලා ආයේ copy කරන්න.`,
failed:"Copy එක නැවතුණා. Phone එකේ PhotoWise ඇරලා තියන්න.",retry:"ඉතිරි ටික ආයේ ගන්න",lost:"Phone එක උත්තර දෙන්නේ නැහැ. ඒකේ PhotoWise ඇරලා backup screen එක තියන්න.",day:"si-LK",wrong:"Code එක වැරදියි.",locked:"වැරදි codes වැඩියි. විනාඩියක් ඉන්න."}};
const L=T.__LANG__,$=i=>document.getElementById(i);document.querySelectorAll("[data-t]").forEach(e=>e.textContent=L[e.dataset.t]);
const size=b=>b<1?"0 KB":b>=1e9?(b/1e9).toFixed(b>=1e10?1:2)+" GB":b>=1e6?(b/1e6).toFixed(b>=1e7?0:1)+" MB":Math.max(1,Math.round(b/1e3))+" KB",
len=s=>{s=Math.round(s);const h=Math.floor(s/3600),m=Math.floor(s/60)%60,x=String(s%60).padStart(2,"0");return h?`${h}:${String(m).padStart(2,"0")}:${x}`:`${m}:${x}`};
let shelves=[],shelf="",items=[],view=[],drawn=0,chosen=new Map,job=null,timer=0,running=false;
async function api(p,o){const r=await fetch(p,o);if(r.status==401){location.reload();throw 0}if(!r.ok)throw new Error(await r.text());return r.json()}
$("login").querySelector("form").onsubmit=async e=>{e.preventDefault();$("codeErr").textContent="";try{const r=await fetch("/api/login",{method:"POST",body:$("code").value});if(!r.ok){$("codeErr").textContent=r.status==429?L.locked:L.wrong;$("code").select();return}open()}catch{$("codeErr").textContent=L.lost}};
async function open(){shelves=await api("/api/shelves");$("login").hidden=true;$("app").hidden=false;const s=shelves.find(x=>x.key=="large"&&x.count)||shelves.find(x=>x.count)||shelves[0];await pick(s.key)}
function side(){$("shelves").replaceChildren(...shelves.map(s=>{const b=document.createElement("button");b.className="shelf";b.dataset.key=s.key;b.setAttribute("aria-current",s.key==shelf);b.innerHTML="<b></b><span class=num></span>";b.firstChild.textContent=L[s.key];b.lastChild.textContent=L.items(s.count.toLocaleString(),size(s.bytes));b.onclick=()=>pick(s.key);return b}))}
async function pick(k){shelf=k;side();$("title").textContent=L[k];$("grid").replaceChildren();items=await api("/api/items?shelf="+k);if(shelf==k)filter()}
function filter(){const m=+$("min").value,o=$("order").value;view=items.filter(i=>i.bytes>=m&&(!$("unsent").checked||!i.sent)).sort((a,b)=>o=="big"?b.bytes-a.bytes:o=="new"?(b.date||0)-(a.date||0):(a.date||0)-(b.date||0));drawn=0;$("grid").replaceChildren();$("empty").hidden=view.length>0;more();foot()}
function more(){const f=document.createDocumentFragment();for(const i of view.slice(drawn,drawn+120)){const b=document.createElement("button");b.className="f";b.dataset.id=i.id;b.setAttribute("aria-pressed",chosen.has(i.id));
const day=i.date?new Date(i.date*1e3).toLocaleDateString(L.day,{day:"numeric",month:"short",year:"numeric"}):"";b.innerHTML='<span class=p><img alt="" loading=lazy><svg viewBox="0 0 100 100" preserveAspectRatio=none fill=none stroke="#4CD9AE" stroke-width=5 stroke-linecap=round><path vector-effect=non-scaling-stroke d="M30 8C70-4 99 22 95 55 91 90 52 101 24 88 0 76-2 38 18 17 30 5 52 2 68 6"/></svg></span><small class=num><b></b><br><span></span></small>';
b.querySelector("img").onerror=e=>e.target.style.visibility="hidden";b.querySelector("img").src="/api/thumb?id="+encodeURIComponent(i.id);b.querySelector("b").textContent=size(i.bytes);b.querySelector("small span").textContent=day;b.setAttribute("aria-label",(i.video?"Video ":"Photo ")+day+" "+size(i.bytes));
const p=b.firstChild;if(i.video){const t=document.createElement("span");t.className="t";t.textContent="▶ "+len(i.seconds);p.append(t)}if(i.sent){const t=document.createElement("span");t.className="s";t.textContent=L.sent;p.append(t)}
b.onclick=()=>{chosen.has(i.id)?chosen.delete(i.id):chosen.set(i.id,i.bytes);b.setAttribute("aria-pressed",chosen.has(i.id));foot()};f.append(b)}drawn+=120;$("grid").append(f)}
new IntersectionObserver(e=>{if(e[0].isIntersecting&&drawn<view.length)more()},{rootMargin:"900px"}).observe($("more"));
function press(){document.querySelectorAll(".f").forEach(b=>b.setAttribute("aria-pressed",chosen.has(b.dataset.id)))}
function foot(){const all=view.length>0&&view.every(i=>chosen.has(i.id));$("all").textContent=all?L.selNone:L.selAll(view.length.toLocaleString());$("all").disabled=!view.length||running;$("copy").textContent=L.copy;$("copy").disabled=!chosen.size||running;$("clear").hidden=!chosen.size||running;if(!running){$("state").textContent=chosen.size?L.picked(chosen.size.toLocaleString(),size([...chosen.values()].reduce((a,b)=>a+b,0))):L.none;$("prog").hidden=true}}
$("all").onclick=()=>{const all=view.every(i=>chosen.has(i.id));for(const i of view)all?chosen.delete(i.id):chosen.set(i.id,i.bytes);press();foot()};$("clear").onclick=()=>{chosen.clear();press();foot()};
$("min").onchange=$("order").onchange=$("unsent").onchange=filter;
function note(...lines){$("note").hidden=!lines.length;$("note").replaceChildren(...lines.map(l=>{if(l instanceof Node)return l;const p=document.createElement("p");p.textContent=l;return p}))}
$("copy").onclick=async()=>{try{const j=await api("/api/job",{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({ids:[...chosen.keys()]})});note(...(j.parts.length>1?[L.multi]:[]));run(j)}catch(e){note(e.message||L.lost)}};
function run(j){job=j;running=true;foot();next()}
function next(){const n=job.parts.findIndex(p=>p.state=="waiting");if(n<0)return finish();const a=document.createElement("a");a.href=`/get/${job.job}/${n}`;a.download="";document.body.append(a);a.click();a.remove();$("state").textContent=L.wait;watch(n,0)}
function watch(n,misses){clearTimeout(timer);timer=setTimeout(async()=>{let j;try{j=await api("/api/job")}catch{if(misses>8){$("state").textContent=L.lost}return watch(n,misses+1)}job=j;const p=j.parts[n],total=j.parts.reduce((a,x)=>a+x.bytes,0),got=j.parts.reduce((a,x)=>a+Math.min(x.sent,x.bytes),0);
if(p.state!="waiting"){$("prog").hidden=false;$("prog").value=total?got/total:0;$("state").textContent=L.busy(n+1,j.parts.length,size(got),size(total))}
if(p.state=="done")return next();if(p.state=="failed")return stop();watch(n,0)},700)}
function stop(){running=false;foot();const b=document.createElement("button");b.className="quiet";b.textContent=L.retry;b.onclick=()=>{note();job.parts.forEach(p=>{if(p.state=="failed")p.state="waiting"});run(job)};note(L.failed,b)}
async function finish(){running=false;const miss=job.parts.reduce((a,p)=>a+p.missing,0),n=job.parts.reduce((a,p)=>a+p.items,0)-miss;chosen.clear();shelves=await api("/api/shelves");await pick(shelf);note(L.done(n.toLocaleString()),L.check,...(miss?[L.missing(miss)]:[]))}
fetch("/api/shelves").then(r=>{if(r.ok)open()});
</script></body></html>
"""#
}
