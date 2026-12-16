// Original procedural 3D geometry. No external models, shaders, CDN, or runtime dependencies.
// A single small WebGL context, three reusable meshes and a lightweight directional light shader.
const VERTEX = `attribute vec3 position; attribute vec3 normal;
uniform mat4 model; uniform mat3 normalMatrix; uniform vec2 viewport;
varying vec3 n; varying vec3 p;
void main(){vec4 world=model*vec4(position,1.0);p=world.xyz;n=normalize(normalMatrix*normal);gl_Position=vec4(world.x/viewport.x,world.y/viewport.y,-world.z/8.0,1.0);}`;
const FRAGMENT = `precision mediump float; varying vec3 n; varying vec3 p;
uniform vec3 color; uniform float emission; uniform float roughness;
void main(){vec3 N=normalize(n);vec3 L=normalize(vec3(-0.55,0.85,1.0));vec3 H=normalize(L+vec3(0.0,0.0,1.0));
float diffuse=max(dot(N,L),0.0);float rim=pow(1.0-max(N.z,0.0),2.0);float spec=pow(max(dot(N,H),0.0),mix(72.0,12.0,roughness));
vec3 rgb=color*(0.43+0.58*diffuse)+vec3(0.18,0.31,0.40)*rim+vec3(0.65,0.78,0.89)*spec*(1.0-roughness)*0.48;
rgb=mix(rgb,color,emission);gl_FragColor=vec4(clamp(rgb,0.0,1.0),1.0);}`;
const PI=Math.PI;
function shader(gl,type,source){const sh=gl.createShader(type);gl.shaderSource(sh,source);gl.compileShader(sh);if(!gl.getShaderParameter(sh,gl.COMPILE_STATUS)){const error=gl.getShaderInfoLog(sh);gl.deleteShader(sh);throw new Error(error);}return sh;}
function geometry(gl, sample, rows=24,cols=36){const values=[];const at=(r,c)=>sample(r/rows,c/cols);for(let r=0;r<rows;r++)for(let c=0;c<cols;c++){for(const [rr,cc] of [[r,c],[r+1,c],[r+1,c+1],[r,c],[r+1,c+1],[r,c+1]])values.push(...at(rr,cc));}const buffer=gl.createBuffer();gl.bindBuffer(gl.ARRAY_BUFFER,buffer);gl.bufferData(gl.ARRAY_BUFFER,new Float32Array(values),gl.STATIC_DRAW);return {buffer,count:values.length/6};}
const signedPow=(x,e)=>Math.sign(x)*Math.abs(x)**e;
function globe(power=1){return (u,v)=>{const t=PI*(u-.5),a=v*PI*2;const x=signedPow(Math.cos(t),power)*signedPow(Math.sin(a),power),y=signedPow(Math.sin(t),power),z=signedPow(Math.cos(t),power)*signedPow(Math.cos(a),power);const q=2/power-1;const nx=signedPow(x,q),ny=signedPow(y,q),nz=signedPow(z,q);return [x,y,z,nx,ny,nz];};}
function torus(u,v){const a=u*PI*2,b=v*PI*2,r=.21;const c=Math.cos(a),s=Math.sin(a),cb=Math.cos(b),sb=Math.sin(b);return [(1+r*cb)*c,(1+r*cb)*s,r*sb,c*cb,s*cb,sb];}
function cylinder(u,v){const a=v*PI*2,s=Math.sin(a),c=Math.cos(a);return [s,2*u-1,c,s,0,c];}
function rotate(x,y,z,rx,ry,rz){let a=y*Math.cos(rx)-z*Math.sin(rx),b=y*Math.sin(rx)+z*Math.cos(rx);y=a;z=b;a=x*Math.cos(ry)+z*Math.sin(ry);b=-x*Math.sin(ry)+z*Math.cos(ry);x=a;z=b;return [x*Math.cos(rz)-y*Math.sin(rz),x*Math.sin(rz)+y*Math.cos(rz),z];}
const palette={pearl:[.74,.86,.94],steel:[.31,.48,.62],navy:[.035,.095,.16],glass:[.035,.11,.18],mint:[.45,1,.89],cyan:[.18,.72,.93],coffee:[.29,.13,.07],mug:[.23,.76,.72],cream:[.85,.98,.96]};

export function createJarvisRenderer(canvas){
  const gl=canvas.getContext('webgl',{alpha:true,antialias:true,premultipliedAlpha:false,powerPreference:'low-power'});if(!gl)return null;
  let vertex,fragment,program; const meshes={};
  try{
    vertex=shader(gl,gl.VERTEX_SHADER,VERTEX);fragment=shader(gl,gl.FRAGMENT_SHADER,FRAGMENT);program=gl.createProgram();gl.attachShader(program,vertex);gl.attachShader(program,fragment);gl.linkProgram(program);if(!gl.getProgramParameter(program,gl.LINK_STATUS))throw new Error('Jarvis shader linking failed');
    gl.useProgram(program);meshes.round=geometry(gl,globe(.58));meshes.sphere=geometry(gl,globe(1));meshes.ring=geometry(gl,torus,28,12);meshes.cylinder=geometry(gl,cylinder,1,32);
  }catch(error){Object.values(meshes).forEach(m=>gl.deleteBuffer(m.buffer));if(program)gl.deleteProgram(program);if(vertex)gl.deleteShader(vertex);if(fragment)gl.deleteShader(fragment);throw error;}
  gl.deleteShader(vertex);gl.deleteShader(fragment);
  const attr={position:gl.getAttribLocation(program,'position'),normal:gl.getAttribLocation(program,'normal')};
  const uniform=Object.fromEntries(['model','normalMatrix','viewport','color','emission','roughness'].map(k=>[k,gl.getUniformLocation(program,k)]));
  gl.enableVertexAttribArray(attr.position);gl.enableVertexAttribArray(attr.normal);gl.enable(gl.DEPTH_TEST);gl.clearColor(0,0,0,0);
  let tilt=0,bob=0,headTilt=0;
  function shape(mesh,color,x,y,z,sx,sy,sz,rx=0,ry=0,rz=0,emission=0,roughness=.32){
    const center=rotate(x,y,z,0,tilt,0);const axes=[[1,0,0],[0,1,0],[0,0,1]].map(([a,b,c])=>rotate(...rotate(a,b,c,rx,ry,rz),0,tilt,0));
    const scaled=axes.flatMap((a,i)=>[a[0]*[sx,sy,sz][i],a[1]*[sx,sy,sz][i],a[2]*[sx,sy,sz][i],0]);
    const normals=axes.flatMap((a,i)=>a.map(n=>n/[sx,sy,sz][i]));
    gl.uniformMatrix4fv(uniform.model,false,new Float32Array([...scaled,center[0],center[1]+bob,center[2],1]));gl.uniformMatrix3fv(uniform.normalMatrix,false,new Float32Array(normals));
    gl.uniform3fv(uniform.color,palette[color]);gl.uniform1f(uniform.emission,emission);gl.uniform1f(uniform.roughness,roughness);
    const m=meshes[mesh];gl.bindBuffer(gl.ARRAY_BUFFER,m.buffer);gl.vertexAttribPointer(attr.position,3,gl.FLOAT,false,24,0);gl.vertexAttribPointer(attr.normal,3,gl.FLOAT,false,24,12);gl.drawArrays(gl.TRIANGLES,0,m.count);
  }
  function render(seconds,state,motion=true){
    const size=Math.min(384,Math.max(100,Math.round(canvas.clientWidth*Math.min(window.devicePixelRatio||1,2))));const h=Math.round(size*1.07);if(canvas.width!==size||canvas.height!==h){canvas.width=size;canvas.height=h;gl.viewport(0,0,size,h);}
    gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);gl.uniform2f(uniform.viewport,1.63,1.74);const t=motion?seconds:0;tilt=-.13+.10*Math.sin(t*.85);bob=motion?.055*Math.sin(t*2):0;headTilt=state==='error' ? -.10 : .035*Math.sin(t*1.1);
    const head=(mesh,color,x,y,z,sx,sy,sz,emission=0)=>{const p=rotate(x,y-.51,z,0,0,headTilt);shape(mesh,color,p[0],p[1]+.51,p[2],sx,sy,sz,0,0,headTilt,emission);};
    // Torso, floating thruster, shoulder joints, polished shell and dark inset visor.
    shape('round','steel',0,-.69,0,.47,.49,.35);shape('round','pearl',0,-.64,.08,.45,.43,.34);shape('round','navy',0,-.62,.37,.26,.24,.09);shape('round','mint',0,-.62,.455,.095,.11,.025,0,0,.65,.8);shape('sphere','cyan',0,-1.05,0,.21,.075,.19,0,0,0,.55);
    head('round','steel',0,.42,-.05,1.05,.77,.59);head('round','pearl',0,.46,.04,1.02,.74,.60);head('round','navy',0,.43,.37,.88,.59,.39);head('round','glass',0,.45,.43,.83,.54,.36);
    for(const sign of [-1,1]){head('round','steel',sign*1.025,.40,0,.14,.31,.30);head('round','mint',sign*1.07,.40,.15,.072,.20,.12,.65);}
    head('sphere','steel',-.15,1.25,0,.05,.18,.05);head('sphere','mint',-.15,1.40,0,.095,.095,.095,.75);
    const blink=motion&&Math.sin(t*1.05)>.995?.10:1;const eyeLook=state==='listening'?0:.045*Math.sin(t*.9);const eyeHeight=state==='error'?.15:state==='success'?.16:.19;
    for(const sign of [-1,1]){head('round','mint',sign*.36+eyeLook,.53,.79,.115,Math.max(.018,eyeHeight*blink),.045,.95);head('sphere','cream',sign*.36+eyeLook-.027,.59,.826,.027,.028,.012,1);}
    const mouthSize=state==='responding'?.045+.035*Math.abs(Math.sin(t*8)):.034;head('sphere','cyan',0,.20,.785,.105,mouthSize,.03,.65);
    // Each hand moves as part of a jointed limb; the mug is attached to the right hand.
    for(const side of [-1,1]){
      const shoulder=[side*.48,-.50,.02];const sip=state==='thinking'&&side===1?(motion?Math.max(0,Math.sin(t*1.48-.4))**1.7:.75):0;
      const wave=state==='greeting'&&side===-1?(motion?.5+.45*Math.sin(t*5):.65):0;
      const celebrate=state==='success'?(motion?.35+.25*Math.sin(t*8):.5):0;
      const elbow=[side*(.63+.10*wave),-.83+.43*wave+.25*celebrate,.09];
      const hand=[side*(.75-.47*sip),-1.02+1.07*sip+.91*wave+.53*celebrate,.13+.60*sip+.08*wave];
      const limb=(a,b)=>{const d=b.map((n,i)=>n-a[i]);const len=Math.hypot(...d);const rz=Math.atan2(-d[0],d[1]),rx=Math.asin(d[2]/Math.max(.001,len));shape('sphere','pearl',...a.map((n,i)=>(n+b[i])/2),.125,len/2+.065,.12,rx,0,rz);};
      shape('sphere','steel',...shoulder,.15,.16,.15);limb(shoulder,elbow);shape('sphere','steel',...elbow,.11,.11,.11);limb(elbow,hand);shape('round','pearl',...hand,.13,.12,.13);
      if(state==='thinking'&&side===1){const [x,y,z]=hand;const mx=x+.14,my=y+.10,mz=z+.10;shape('cylinder','mug',mx,my,mz,.19,.20,.19,0,0,0,0,.25);shape('sphere','mug',mx,my-.19,mz,.19,.04,.19);shape('sphere','coffee',mx,my+.196,mz,.15,.017,.15,0,0,0,0,.75);shape('ring','cream',mx,my+.20,mz,.157,.157,.06,PI/2,0,0);shape('ring','mug',mx+.23,my,mz,.105,.115,.055);}
    }
  }
  return {render,dispose(){Object.values(meshes).forEach(m=>gl.deleteBuffer(m.buffer));gl.deleteProgram(program);}};
}
