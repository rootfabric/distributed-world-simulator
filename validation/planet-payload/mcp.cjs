const {createRequire}=require('module');
const local=createRequire(process.env.LOCALAPPDATA+'/npm-cache/_npx/b372bfc04e8cdaa2/node_modules/breakpoint-mcp/package.json');
const {Client}=local('@modelcontextprotocol/sdk/client/index.js');
const {StdioClientTransport}=local('@modelcontextprotocol/sdk/client/stdio.js');
const env={...process.env,BREAKPOINT_TOOLSETS:'cli,runtime,processes',BREAKPOINT_PRIVILEGED_GROUPS:'code-execution',BREAKPOINT_RUNTIME_DISABLED:'0'};
const tr=new StdioClientTransport({command:'node',args:[process.env.LOCALAPPDATA+'/npm-cache/_npx/b372bfc04e8cdaa2/node_modules/breakpoint-mcp/dist/index.js'],env,stderr:"ignore"});
const c=new Client({name:'crash-check',version:'1'});
async function call(name,args={}){
const res=await c.callTool({name,arguments:args});
const out=res.content[0].text; if(res.isError)throw Error(out.slice(0,350));
try{return JSON.parse(out)}catch{return out}}
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
async function main(){
await c.connect(tr);
try{
console.log(await call("godot_version"));
let managed=await call("godot_run_managed",{scene:"res://scripts/research/fabric_planet/crash_range.tscn",wait_timeout_ms:8000});
const id=managed.id;
console.log("managed",id);
try{
for(let i=0;i<30;i++){
 await sleep(300);
 try{if(JSON.stringify(await call("runtime_get_tree",{max_depth:2})).includes('Crash'))break}catch{}
}
const state=async()=>{await sleep(310);const s=await call('runtime_get_property',{path:'/root/Crash',property:'status'});return JSON.parse(s.value)};
const input=async event=>{await call('runtime_inject_input',{event,confirm:true});await sleep(80)};
const key=async keycode=>{try{await input({kind:'key',keycode,pressed:true})}finally{await input({kind:'key',keycode,pressed:false})}}
const vec=([x,y])=>({__type__:'Vector2',x,y});
const move=(p,rel=[0,0])=>input({kind:"mouse_motion",position:vec(p),relative:vec(rel)});
const click=async(p,to=p)=>{await move(p);try{await input({kind:"mouse_button",button:1,pressed:true,position:vec(p)});if(p!==to){await move([p[0]+25,p[1]],[25,0]);await move(to,[to[0]-p[0]-25,to[1]-p[1]]);await move(to,[1,1])}}finally{await input({kind:"mouse_button",button:1,pressed:false,position:vec(to)})}}
const picture=async name=>{
 const pic=await c.callTool({name:"runtime_screenshot",arguments:{}});
 const block=pic.content.find(x=>x.type==='image');if(!block)throw Error("no image");
 require("fs").writeFileSync("artifacts/payload/"+name+".png",Buffer.from(block.data,"base64"));};
const until=async predicate=>{for(let i=0;i<80;i++){let s=await state();if(predicate(s)){console.log(JSON.stringify(s));return s}}throw Error("timeout "+JSON.stringify(await state()))};
await until(x=>x.loaded&&x.mass===4392&&!x.busy);
await key(88);await until(x=>x.cut);await picture('lift');
await key(50);await key(87);await until(x=>x.kind===1&&x.mass===1336&&x.mode===1);
const choose=async(x,n)=>{for(let i=0;i<4;i++){await click([x,211]);let v=await state();if(v.level===n)return}throw Error('level')};
await choose(1074,1);await key(85);await until(x=>!x.loaded&&x.mass===1018&&Math.abs(x.speed-15)<.01);
await key(85);await until(x=>x.loaded&&x.mass===1336&&Math.abs(x.speed-15)<.01);await picture("car");
await key(32);await until(x=>x.hits&&!x.busy&&x.loose>0);await picture("shift");
await key(86);await until(x=>x.hits&&!x.busy&&x.loose>0);await picture("repeat");
await key(75);await key(75);await until(x=>x.mounts===2);
await key(32);await until(x=>x.hits&&!x.busy);await picture("strong");
await key(75);await choose(1172,2);await key(32);await until(x=>x.failures>0&&!x.busy);await picture("wreck");
await key(49);await key(81);await key(88);await until(x=>!x.cut&&x.kind===0&&x.mass===118);await picture("cart");
await key(88);await key(32);await until(x=>x.cut&&!x.busy&&x.loose===1&&x.hits);await picture("pallet");
await key(76);await until(x=>!x.loaded&&!x.layered);await key(76);await until(x=>x.loaded&&x.layered);
console.log("INPUT_DONE");
const out=await call("godot_output",{id,since_seq:0,stream:"both"}); const errors=out.lines.filter(x=>x.text.includes("ERROR")); console.log("errors",errors);if(errors.length){console.log(out.lines.slice(0,8));process.exitCode=1}
}catch(e){process.exitCode=1;console.log(String(e).slice(0,300));console.log(JSON.stringify(await call("godot_output",{id,since_seq:0,stream:"both"})).slice(-1100))}
finally{if(id) await call("godot_stop",{id,confirm:true})}
}finally{await c.close()}
}
main().catch(e=>{console.log(String(e).slice(0,500));process.exitCode=1})
