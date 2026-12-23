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
let managed=await call("godot_run_managed",{scene:"res://scripts/research/fabric_planet/beam_range.tscn",wait_timeout_ms:8000});
const id=managed.id;
console.log("managed",id);
try{
for(let i=0;i<30;i++){
 await sleep(300);
 try{if(JSON.stringify(await call("runtime_get_tree",{max_depth:2})).includes('Beams'))break}catch{}
}
const state=async()=>{await sleep(160);const s=await call('runtime_get_property',{path:'/root/Beams',property:'status'});return JSON.parse(s.value)};
const input=async event=>{await call('runtime_inject_input',{event,confirm:true});await sleep(80)};
const key=async keycode=>{try{await input({kind:'key',keycode,pressed:true})}finally{await input({kind:'key',keycode,pressed:false})}}
const vec=([x,y])=>({__type__:'Vector2',x,y});
const move=(p,rel=[0,0])=>input({kind:"mouse_motion",position:vec(p),relative:vec(rel)});
const click=async(p,to=p)=>{await move(p);try{await input({kind:"mouse_button",button:1,pressed:true,position:vec(p)});if(p!==to){await move([p[0]+25,p[1]],[25,0]);await move(to,[to[0]-p[0]-25,to[1]-p[1]]);await move(to,[1,1])}}finally{await input({kind:"mouse_button",button:1,pressed:false,position:vec(to)})}}
const picture=async name=>{
 const pic=await c.callTool({name:"runtime_screenshot",arguments:{}});
 const block=pic.content.find(x=>x.type==='image');if(!block)throw Error("no image");
 require("fs").writeFileSync("artifacts/beam/"+name+".png",Buffer.from(block.data,"base64"));};
const until=async predicate=>{for(let i=0;i<126;i++){let s=await state();if(predicate(s)){console.log(JSON.stringify(s));return s}}throw Error("timeout "+JSON.stringify(await state()))};
await until(x=>x.samples.length===3)
await picture('ready')
for(const code of [49,50,51,52,53,54]){
 await key(72);await key(code);await key(32);await until(x=>x.samples[0].hits===1&&!x.busy)
 await sleep(650);await picture("shot"+(code-48))
}
await key(72);await key(52);await click([510,360]);await until(x=>x.samples[1].hits===1&&!x.busy)
await move([510,360]);await key(70);await until(x=>x.samples[1].hits===2&&!x.busy);await picture('offset')
await key(72);await key(51);for(let i=1;i<=3;i++){await key(32);await until(x=>x.samples[2].hits===i&&!x.busy)}await picture('repeated')
console.log("INPUT_DONE");
const out=await call("godot_output",{id,since_seq:0,stream:"both"}); const errors=out.lines.filter(x=>x.text.includes("ERROR")); console.log("errors",errors);if(errors.length){console.log(out.lines.slice(0,8));process.exitCode=1}
}catch(e){process.exitCode=1;console.log(String(e).slice(0,300));console.log(JSON.stringify(await call("godot_output",{id,since_seq:0,stream:"both"})).slice(-1100))}
finally{if(id) await call("godot_stop",{id,confirm:true})}
}finally{await c.close()}
}
main().catch(e=>{console.log(String(e).slice(0,500));process.exitCode=1})
