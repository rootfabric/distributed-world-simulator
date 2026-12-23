const {createRequire}=require('module');
const local=createRequire(process.env.LOCALAPPDATA+'/npm-cache/_npx/b372bfc04e8cdaa2/node_modules/breakpoint-mcp/package.json');
const {Client}=local('@modelcontextprotocol/sdk/client/index.js');
const {StdioClientTransport}=local('@modelcontextprotocol/sdk/client/stdio.js');
const env={...process.env,BREAKPOINT_TOOLSETS:'cli,runtime,processes',BREAKPOINT_PRIVILEGED_GROUPS:'code-execution',BREAKPOINT_RUNTIME_DISABLED:'0'};
const tr=new StdioClientTransport({command:'node',args:[process.env.LOCALAPPDATA+'/npm-cache/_npx/b372bfc04e8cdaa2/node_modules/breakpoint-mcp/dist/index.js'],env,stderr:"ignore"});
const c=new Client({name:'ev-check',version:'1'});
async function call(name,args={}){
const res=await c.callTool({name,arguments:args});
const out=res.content[0].text; if(res.isError)throw Error(out.slice(0,350));
try{return JSON.parse(out)}catch{return out}}
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
async function main(){
await c.connect(tr);
try{
console.log(await call("godot_version"));
let managed=await call("godot_run_managed",{scene:"res://scripts/research/fabric_planet/ev_range.tscn",wait_timeout_ms:8000});
const id=managed.id;
console.log("managed",id);
try{
for(let i=0;i<30;i++){
 await sleep(300);
 try{if(JSON.stringify(await call("runtime_get_tree",{max_depth:2})).includes('EV'))break}catch{}
}
const state=async()=>{await sleep(160);const s=await call('runtime_get_property',{path:'/root/EV',property:'status'});return JSON.parse(s.value)};
const input=async event=>{await call('runtime_inject_input',{event,confirm:true});await sleep(80)};
const key=async keycode=>{try{await input({kind:'key',keycode,pressed:true})}finally{await input({kind:'key',keycode,pressed:false})}}
const vec=([x,y])=>({__type__:'Vector2',x,y});
const move=(p,rel=[0,0])=>input({kind:"mouse_motion",position:vec(p),relative:vec(rel)});
const click=async(p,to=p)=>{await move(p);try{await input({kind:"mouse_button",button:1,pressed:true,position:vec(p)});if(p!==to){await move([p[0]+25,p[1]],[25,0]);await move(to,[to[0]-p[0]-25,to[1]-p[1]]);await move(to,[1,1])}}finally{await input({kind:"mouse_button",button:1,pressed:false,position:vec(to)})}}
const picture=async name=>{
 const pic=await c.callTool({name:"runtime_screenshot",arguments:{}});
 const block=pic.content.find(x=>x.type==='image');if(!block)throw Error("no image");
 require("fs").writeFileSync("artifacts/ev/"+name+".png",Buffer.from(block.data,"base64"));};
const until=async predicate=>{for(let i=0;i<126;i++){let s=await state();if(predicate(s)){console.log(JSON.stringify(s));return s}}throw Error("timeout "+JSON.stringify(await state()))};
await until(s=>s.live===4&&s.parked);
await picture('start');
const hold=(keycode,pressed)=>input({kind:"key",keycode,pressed});
await click([705,473]);await until(s=>s.flat===1&&s.live===4);
await picture("puncture");
await key(52);await click([752,507]);await until(s=>s.live===3&&s.bodies>=2);
await sleep(750);await picture("break");
await hold(87,true);await until(s=>s.watts===18000&&s.speed>1);await picture("three");await hold(87,false);
await key(72);await key(52);await click([572,388]);await until(s=>s.failed);
await hold(87,true);await sleep(400);await until(s=>s.failed&&s.watts===0);await picture("battery");await hold(87,false);
await key(72);await key(67);await hold(87,true);await hold(65,true);
await until(s=>s.chase&&s.watts===24000&&s.z< -1);await picture("drive");await hold(65,false);await hold(87,false);
await hold(32,true);await until(s=>s.parked);await hold(32,false);
await key(72);await key(49);await move([583,337]);await input({kind:"mouse_button",button:1,pressed:true,position:vec([583,337])});await sleep(480);await input({kind:"mouse_button",button:1,pressed:false,position:vec([583,337])});
await until(s=>s.peak>1&&s.hits>=2);await key(82);await until(s=>s.heat);await picture("heat");
await key(70);await until(s=>s.demo>1&&s.watts===24000);await until(s=>s.demo>315&&s.flat===1);await until(s=>s.demo>490&&s.watts===18000);await until(s=>s.demo===0&&s.hits===3);
await picture("demo");
console.log("INPUT_DONE");
const out=await call("godot_output",{id,since_seq:0,stream:"both"}); const errors=out.lines.filter(x=>x.text.includes("ERROR")); console.log("errors",errors);if(errors.length){console.log(out.lines.slice(0,8));process.exitCode=1}
}catch(e){process.exitCode=1;console.log(String(e).slice(0,300));console.log(JSON.stringify(await call("godot_output",{id,since_seq:0,stream:"both"})).slice(-1100))}
finally{if(id) await call("godot_stop",{id,confirm:true})}
}finally{await c.close()}
}
main().catch(e=>{console.log(String(e).slice(0,500));process.exitCode=1})
