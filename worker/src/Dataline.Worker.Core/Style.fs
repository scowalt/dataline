module Dataline.Worker.Core.Style

let css =
    """
:root{color-scheme:light dark;--bg:#f4f4f2;--fg:#1c1c1c;--dim:#63635f;--line:#dcdcd8;--panel:#fff;--ok:#2e8b57;--bad:#c93434;--slow:#b9800f;--link:#1d5fa8}
@media (prefers-color-scheme:dark){:root{--bg:#121211;--fg:#ececea;--dim:#a3a39d;--line:#383835;--panel:#1c1c1a;--ok:#4cb47c;--bad:#f06a6a;--slow:#e0a93a;--link:#86bdf5}}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--fg);font:14px/1.45 system-ui,sans-serif;font-variant-numeric:tabular-nums;overflow-wrap:anywhere}
main{max-width:720px;margin:0 auto;padding:16px}
a{color:var(--link)}
h1,h2,h3,p,ol,ul,dl{margin:0}
h1{font-size:22px;line-height:1.2;letter-spacing:-.01em;margin:2px 0 6px;text-wrap:balance}
h2{font-size:15px;font-weight:600;margin:24px 0 8px}
h3{font-size:13px;font-weight:600;margin:16px 0 6px}
nav{display:flex;gap:16px;margin-bottom:12px;font-size:13px}
.sheet{background:var(--panel);border:1px solid var(--line);border-radius:10px;padding:20px;margin-bottom:16px}
.meta{color:var(--dim);font-size:13px;margin-bottom:10px}
.note{margin-top:8px}
.chain{display:flex;margin:22px 0 4px}
.node{flex:1 1 0;min-width:0;position:relative;text-align:center;font-size:12px;overflow-wrap:normal}
.node .tip{margin-left:2px}
.dot{display:grid;place-items:center;width:44px;height:44px;margin:0 auto 6px;border:2px solid var(--ok);border-radius:50%}
.node.broken .dot{border-color:var(--bad);color:var(--bad)}
.node.unsure .dot{border-color:var(--line);color:var(--dim)}
.node small{display:block;color:var(--dim);font-size:12px;padding:0 3px}
.node[class*=in-]::before{content:"";position:absolute;top:21px;left:calc(-50% + 25px);width:calc(100% - 50px);height:3px;border-radius:2px;background:var(--ok)}
.node.in-broken::before{background:repeating-linear-gradient(90deg,var(--bad) 0 5px,transparent 5px 8px)}
.node.in-unsure::before{background:var(--line)}
.ic{width:20px;height:20px;fill:none;stroke:currentColor;stroke-width:1.8;stroke-linecap:round;stroke-linejoin:round}
.steps{padding:0;list-style:none;counter-reset:s;display:grid;gap:10px}
.steps li{counter-increment:s;display:grid;grid-template-columns:22px 1fr;gap:8px}
.steps li::before{content:counter(s);font-weight:600;color:var(--dim)}
.steps b{display:block;font-weight:600}
.steps span{color:var(--dim)}
.row{display:grid;gap:4px 10px;align-items:baseline;padding:9px 0;border-top:1px solid var(--line)}
.row.device:first-child{border-top:0;padding-top:0}
.drop{grid-template-columns:14px 100px 1fr auto}
.drop.named{grid-template-columns:14px 100px 1fr 130px 90px}
.sw{width:10px;height:10px;border-radius:3px;align-self:center;display:inline-block}
.sw.out{background:var(--bad)}.sw.slow{background:var(--slow)}.sw.up{background:var(--ok)}
.tally{display:grid;grid-template-columns:128px 1fr 32px;gap:7px 10px;align-items:center;margin-top:16px}
.tally .n{text-align:right}
.bar{width:100%;height:16px;display:block}
.bar .fill{fill:var(--bad)}.bar .zero{fill:var(--line)}
.call{grid-template-columns:150px 1fr 130px;align-items:center;color:inherit;text-decoration:none}
.call .meta{margin:0}
.call:hover .when{text-decoration:underline}
.call .when{color:var(--link)}
.lane{width:100%;height:14px;display:block;border-radius:3px}
.lane .up{fill:var(--ok);opacity:.45}.lane .out{fill:var(--bad)}.lane .slow{fill:var(--slow)}
.key{display:flex;flex-wrap:wrap;gap:14px;color:var(--dim);font-size:12px;margin-top:10px}
.key span{display:inline-flex;gap:6px;align-items:center}
details{margin-top:18px}
summary{cursor:pointer;font-weight:600;font-size:13px}
table{width:100%;border-collapse:collapse;font-size:13px}
th,td{padding:5px 8px 5px 0;border-top:1px solid var(--line);text-align:left;vertical-align:top;font-weight:400}
th{color:var(--dim)}
.facts th{width:42%}
.scroll{overflow-x:auto;overflow-wrap:normal;max-height:360px;overflow-y:auto}
.series{font-size:12px}
.series td,.series th{white-space:nowrap;text-align:right;padding-right:4px}
.tip{border:1px solid var(--line);border-radius:50%;width:17px;height:17px;padding:0;margin-left:4px;font-size:11px;line-height:1;background:none;color:var(--dim);cursor:help;position:relative;vertical-align:1px}
.tip:hover::after,.tip:focus::after{content:attr(data-t);position:absolute;left:50%;bottom:23px;transform:translateX(-50%);width:230px;padding:8px 10px;background:var(--fg);color:var(--panel);border-radius:8px;font-size:12px;line-height:1.4;text-align:left;font-weight:400;z-index:3;white-space:normal}
form{margin:0}
input{font:inherit;color:inherit;background:var(--panel);border:1px solid var(--line);border-radius:8px;padding:7px 10px;min-width:0}
button.act,a.act{font:inherit;display:inline-block;border:1px solid var(--line);background:none;color:inherit;border-radius:8px;padding:7px 12px;cursor:pointer;text-decoration:none}
a.act.main,button.act.main{background:var(--fg);color:var(--bg);border-color:transparent}
.inline{display:flex;gap:8px;flex-wrap:wrap;align-items:center}
.inline input{flex:1 1 200px}
.device{grid-template-columns:1fr auto auto;align-items:center}
.device details{margin:0}
.join{width:100%;margin:10px 0}
ul{padding-left:18px}
li{margin:3px 0}
@media (max-width:620px){
main{padding:10px}
.sheet{padding:16px}
.node,.node small{font-size:11.5px}
.node .tip{width:14px;height:14px;font-size:10px}
.dot{width:36px;height:36px}
.node[class*=in-]::before{top:17px;left:calc(-50% + 20px);width:calc(100% - 40px)}
.drop,.drop.named{grid-template-columns:14px 1fr auto}
.drop>:nth-child(3){grid-column:2/-1;grid-row:2}
.drop.named>:nth-child(4){grid-column:2/-1;grid-row:3}
.drop.named>:nth-child(5){grid-column:3;grid-row:1}
.call{grid-template-columns:1fr auto}
.call>:nth-child(2){grid-column:1/-1;grid-row:2}
.call>:nth-child(3){grid-column:2;grid-row:1}
.tally{grid-template-columns:118px 1fr 28px}
.device{grid-template-columns:1fr auto}
.device>:first-child{grid-column:1/-1}
.tip{position:static}
.tip:hover::after,.tip:focus::after{position:fixed;left:16px;right:16px;bottom:16px;width:auto;transform:none}
}
"""

let setup =
    """
:root{--go:#1669d8}
main{max-width:36rem}
html:not(.phone) main{max-width:42rem}
.setup{font-size:1rem;line-height:1.5}
.setup h1{font-size:1.5rem;margin:0 0 .5rem}
.setup h2{font-size:1.0625rem;line-height:2rem;margin:0}
.setup p{margin-top:.375rem}
.setup .lede,.setup .hint,.setup .unscripted{color:var(--dim)}
.setup .hint{font-size:.875rem}
.setup-steps{list-style:none;padding:0;margin:.75rem 0 0}
.setup-steps>li{display:grid;grid-template-columns:2rem minmax(0,1fr);gap:.75rem;margin:0;padding:.625rem 0;border-top:1px solid var(--line)}
.setup .n{display:grid;place-items:center;width:2rem;height:2rem;border:2px solid var(--line);border-radius:50%;font-weight:600}
.setup .go{display:inline-block;margin-top:.75rem;padding:.625rem 1.125rem;border:2px solid var(--go);border-radius:.625rem;background:none;color:var(--link);font:inherit;font-weight:600;text-align:center;text-decoration:none;cursor:pointer}
.setup .go.first{background:var(--go);color:#fff}
.setup-steps .go{margin-top:.5rem}
.setup .needs{font-size:.875rem}
.setup .stuck{margin-top:.375rem;font-size:.875rem}
.setup .stuck summary{font-size:.875rem;font-weight:400;color:var(--link)}
.setup ul{margin:.25rem 0 0;padding-left:1.125rem}
.setup .address{padding:.375rem .5rem;border:1px dashed var(--line);border-radius:.5rem;background:var(--bg);user-select:all;-webkit-user-select:all}
.setup h1:focus{outline:none}
.setup .quiet{margin-top:1rem;padding:.25rem 0;border:0;background:none;color:var(--link);font:inherit;font-size:.875rem;text-align:left;text-decoration:underline;cursor:pointer}
.setup details{margin-top:1rem}
.setup summary{font-size:1rem;padding:.25rem 0}
.setup details h2{margin-top:.75rem}
.setup details p{margin-top:.75rem}
.setup a:focus-visible,.setup button:focus-visible,.setup summary:focus-visible{outline:3px solid var(--link);outline-offset:3px}
.unseen{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
.on-phone,.with-share,.js .unscripted,.phone .on-mac,.can-share .without-share{display:none}
.phone .on-phone,.can-share .with-share{display:block}
@media (max-width:20em){.setup-steps>li{grid-template-columns:minmax(0,1fr);gap:.25rem}}
"""
