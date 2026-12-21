const {createRequire}=require('module');
const local=createRequire(process.env.LOCALAPPDATA+'/npm-cache/_npx/b372bfc04e8cdaa2/node_modules/breakpoint-mcp/package.json');
const {Client}=local('@modelcontextprotocol/sdk/client/index.js');
const {StdioClientTransport}=local('@modelcontextprotocol/sdk/client/stdio.js');
const env={...process.env,BREAKPOINT_TOOLSETS:'cli,runtime,processes',BREAKPOINT_PRIVILEGED_GROUPS:'code-execution',BREAKPOINT_RUNTIME_DISABLED:'0'};
const tr=new StdioClientTransport({command:'node',args:[process.env.LOCALAPPDATA+'/npm-cache/_npx/b372bfc04e8cdaa2/node_modules/breakpoint-mcp/dist/index.js'],env,stderr:"ignore"});
const c=new Client({name:'highrise-check',version:'1'});
async function call(name,args={}){
const res=await c.callTool({name,arguments:args});
const out=res.content[0].text; if(res.isError)throw Error(out.slice(0,350));
try{return JSON.parse(out)}catch{return out}}
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
async function main(){
await c.connect(tr);
try{
console.log(await call("godot_version"));
let managed=await call("godot_run_managed",{scene:"res://scripts/research/fabric_planet/highrise_range.tscn",wait_timeout_ms:8000});
const id=managed.id;
console.log("managed",id);
try{
for(let i=0;i<30;i++){
 await sleep(300);
 try{if(JSON.stringify(await call("runtime_get_tree",{max_depth:2})).includes('Highrise'))break}catch{}
}
const state=async()=>{await sleep(310);const s=await call('runtime_get_property',{path:'/root/Highrise',property:'status'});return JSON.parse(s.value)};
const input=async event=>{await call('runtime_inject_input',{event,confirm:true});await sleep(80)};
const key=async keycode=>{try{await input({kind:'key',keycode,pressed:true})}finally{await input({kind:'key',keycode,pressed:false})}}
const vec=([x,y])=>({__type__:'Vector2',x,y});
const move=(p,rel=[0,0])=>input({kind:"mouse_motion",position:vec(p),relative:vec(rel)});
const click=async(p,to=p)=>{await move(p);try{await input({kind:"mouse_button",button:1,pressed:true,position:vec(p)});if(p!==to){await move([p[0]+25,p[1]],[25,0]);await move(to,[to[0]-p[0]-25,to[1]-p[1]]);await move(to,[1,1])}}finally{await input({kind:"mouse_button",button:1,pressed:false,position:vec(to)})}}
const picture=async name=>{
 const pic=await c.callTool({name:"runtime_screenshot",arguments:{}});
 const block=pic.content.find(x=>x.type==='image');if(!block)throw Error("no image");
 require("fs").writeFileSync("artifacts/highrise/"+name+".png",Buffer.from(block.data,"base64"));};
const until=async predicate=>{for(let i=0;i<180;i++){let s=await state();if(predicate(s)){console.log(JSON.stringify(s));return s}}throw Error("timeout "+JSON.stringify(await state()))};
let s=await until(x=>!x.busy);
await picture("born");
await click([615,543]);
await until(x=>x.lost===40&&x.active>0);await sleep(3200);await picture("fall");
let end=await until(x=>!x.auto&&!x.busy&&x.lost===40);await picture("result");
if(end.peak<200||Math.abs(end.balance)>0.001)throw Error("collapse");
const choose=async(n,x)=>{
 for(let i=0;i<4;i++){
   await click([x,75]); await sleep(350);
   let status=await state();if(status.floors===n){console.log(JSON.stringify(status));return}
 }
 throw Error("button "+n)
};
await choose(20,770);await choose(30,960);await choose(10,580);
await key(84);await until(x=>x.top&&x.stage===2);await picture("pier");
await until(x=>x.top&&x.lost>=3);await picture("chain");
await until(x=>!x.auto&&!x.busy&&x.lost>=3);
await key(72);s=await until(x=>!x.busy&&!x.hits&&!x.lost);
await click(s.target.map(t=>Math.round(t*0.8)));
await until(x=>x.hits===1);
await key(72);await until(x=>!x.busy&&!x.hits);
console.log("INPUT_DONE");
const out=await call("godot_output",{id,since_seq:0,stream:"both"}); console.log("errors",out.lines.filter(x=>x.text.includes("ERROR")))
}catch(e){process.exitCode=1;console.log(String(e).slice(0,300));console.log(JSON.stringify(await call("godot_output",{id,since_seq:0,stream:"both"})).slice(-1100))}
finally{if(id) await call("godot_stop",{id,confirm:true})}
}finally{await c.close()}
}
main().catch(e=>{console.log(String(e).slice(0,500));process.exitCode=1})
