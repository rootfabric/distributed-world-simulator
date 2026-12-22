const {createRequire}=require('module');
const local=createRequire(process.env.LOCALAPPDATA+'/npm-cache/_npx/b372bfc04e8cdaa2/node_modules/breakpoint-mcp/package.json');
const {Client}=local('@modelcontextprotocol/sdk/client/index.js');
const {StdioClientTransport}=local('@modelcontextprotocol/sdk/client/stdio.js');
const env={...process.env,BREAKPOINT_TOOLSETS:'cli,runtime,processes',BREAKPOINT_PRIVILEGED_GROUPS:'code-execution',BREAKPOINT_RUNTIME_DISABLED:'0'};
const tr=new StdioClientTransport({command:'node',args:[process.env.LOCALAPPDATA+'/npm-cache/_npx/b372bfc04e8cdaa2/node_modules/breakpoint-mcp/dist/index.js'],env,stderr:"ignore"});
const c=new Client({name:'layers-check',version:'1'});
async function call(name,args={}){
const res=await c.callTool({name,arguments:args});
const out=res.content[0].text; if(res.isError)throw Error(out.slice(0,350));
try{return JSON.parse(out)}catch{return out}}
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
async function main(){
await c.connect(tr);
try{
console.log(await call("godot_version"));
let managed=await call("godot_run_managed",{scene:"res://scripts/research/fabric_planet/layers_range.tscn",wait_timeout_ms:8000});
const id=managed.id;
console.log("managed",id);
try{
for(let i=0;i<30;i++){
 await sleep(300);
 try{if(JSON.stringify(await call("runtime_get_tree",{max_depth:2})).includes('Layers'))break}catch{}
}
const state=async()=>{await sleep(160);const s=await call('runtime_get_property',{path:'/root/Layers',property:'status'});return JSON.parse(s.value)};
const input=async event=>{await call('runtime_inject_input',{event,confirm:true});await sleep(80)};
const key=async keycode=>{try{await input({kind:'key',keycode,pressed:true})}finally{await input({kind:'key',keycode,pressed:false})}}
const vec=([x,y])=>({__type__:'Vector2',x,y});
const move=(p,rel=[0,0])=>input({kind:"mouse_motion",position:vec(p),relative:vec(rel)});
const click=async(p,to=p)=>{await move(p);try{await input({kind:"mouse_button",button:1,pressed:true,position:vec(p)});if(p!==to){await move([p[0]+25,p[1]],[25,0]);await move(to,[to[0]-p[0]-25,to[1]-p[1]]);await move(to,[1,1])}}finally{await input({kind:"mouse_button",button:1,pressed:false,position:vec(to)})}}
const picture=async name=>{
 const pic=await c.callTool({name:"runtime_screenshot",arguments:{}});
 const block=pic.content.find(x=>x.type==='image');if(!block)throw Error("no image");
 require("fs").writeFileSync("artifacts/volley/"+name+".png",Buffer.from(block.data,"base64"));};
const until=async predicate=>{for(let i=0;i<126;i++){let s=await state();if(predicate(s)){console.log(JSON.stringify(s));return s}}throw Error("timeout "+JSON.stringify(await state()))};
await until(x=>x.shots===0&&x.stacked);
await key(70);await until(x=>x.shots===8&&x.frame_hits===8&&x.frame_bakes===2&&!x.busy);await picture('near');
await key(72);await key(67);await key(55);await key(70);
await until(x=>x.shots===8&&x.frame_hits===8&&!x.busy);await picture('spread');
await key(72);await key(67);await key(55);await key(70);
await until(x=>x.shots===1&&x.misses===7&&!x.busy);await picture('bore');
await key(72);await key(78);await until(x=>x.players===16);
await key(68);await until(x=>x.shots===3);await picture('heavy');await until(x=>x.shots===4&&x.energy[1]===1200);
await until(x=>x.stage>=7&&!x.auto&&!x.busy);await picture('result');
await key(88);await until(x=>!x.inspect);await picture('stack');
await key(77);await until(x=>!x.stacked&&x.ids.join()==='glass,card');
await key(68);await until(x=>x.shots===2);await picture('first');
await until(x=>x.stage>=8&&!x.auto&&!x.busy);await picture('pair');
await key(81);await key(69);await until(x=>x.ids.join()==='card,stone');
await key(77);await key(66);await until(x=>x.shots===6&&!x.busy);
await picture('series');
for (const tool of [51,55]){
await key(72);await key(tool);await key(66);
await until(x=>x.shots===6&&!x.busy);
await picture(tool===51?'burst84':'burst2')}
await key(72);await click([420,320]);await until(x=>x.shots>=1&&!x.busy);
console.log("INPUT_DONE");
const out=await call("godot_output",{id,since_seq:0,stream:"both"}); const errors=out.lines.filter(x=>x.text.includes("ERROR")); console.log("errors",errors);if(errors.length){console.log(out.lines.slice(0,8));process.exitCode=1}
}catch(e){process.exitCode=1;console.log(String(e).slice(0,300));console.log(JSON.stringify(await call("godot_output",{id,since_seq:0,stream:"both"})).slice(-1100))}
finally{if(id) await call("godot_stop",{id,confirm:true})}
}finally{await c.close()}
}
main().catch(e=>{console.log(String(e).slice(0,500));process.exitCode=1})
