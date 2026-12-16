// 主界面环境色：与 iOS 端 MainWindowAmbientBackground / ArtworkPalette 同一套算法。
// 10×10 采样封面 → HSB 加权循环均值取主色相 → 线性渐变 + 右上角径向辉光，
// 透明度按亮暗主题与「背景色强度」缩放；换歌时颜色淡变，不改动任何布局。
const AMBIENT_FALLBACK={primary:[41,41,51],secondary:[23,23,31]};
const COLLECTION_FALLBACK={primary:[43,39,47],secondary:[245,225,251],isLight:false};
const ambientPalette=new Map();
function hsbToRGB(h,s,b){
  const c=b*s, x=c*(1-Math.abs((h*6)%2-1)), m=b-c, n=Math.floor(h*6)%6;
  const t=[[c,x,0],[x,c,0],[0,c,x],[0,x,c],[x,0,c],[c,0,x]][n];
  return t.map(v=>Math.round(Math.max(0,Math.min(1,v+m))*255));
}
function ambientArtworkURL(url){
  if(!url)return '';
  try{const u=new URL(url);if(!['https:','http:'].includes(u.protocol))return '';u.protocol='https:';u.searchParams.set('param','768y768');return u.href;}catch{return '';}
}
const collectionPaletteKey=(url,aspect,style)=>`collection|${aspect}|${style}|${url}`;
async function ambientPaletteFor(native,url,collectionAspect=0,style='gradient'){
  const key=collectionAspect?collectionPaletteKey(url,collectionAspect,style):url;
  const hit=ambientPalette.get(key);
  if(hit)return hit;
  const image=new Image();
  image.crossOrigin='anonymous';
  image.decoding='async';
  let canvasOK=true;
  await new Promise(resolve=>{image.onload=()=>resolve();image.onerror=()=>{canvasOK=false;resolve();};image.src=url;});
  // 汽水的封面 CDN 不带 CORS 头：crossOrigin='anonymous' 会直接 load 失败，
  // 所以先走「原生取色」这条路，画布只作为兜底。
  if(!canvasOK||!collectionAspect){
    const sample=await native('imageSamples',{url,size:16});
    const grid=sample?.data||[];
    const edge=sample?.w||16;
    const heroSamples=grid;
    const rowBytes=edge*4, startRow=Math.max(0,Math.floor(edge*0.78));
    const data=grid.slice(startRow*rowBytes);
    let colors=collectionEdgeColors(data,style==='gradientDimmed');
    if(collectionAspect&&colors&&colors.primary&&Math.abs(colors.primary[0]-COLLECTION_FALLBACK.primary[0])<3&&Math.abs(colors.primary[1]-COLLECTION_FALLBACK.primary[1])<3)
      colors=collectionEdgeColors(heroSamples,style==='gradientDimmed');
    if(style==='gradientFlow'){
      const flowEdges=collectionFlowEdges(heroSamples,edge,COLLECTION_FALLBACK.primary);
      colors={...collectionEdgeColors(flowEdges.flat().flatMap(rgb=>[...rgb,255])),flowEdges};
    }
    colors={...colors,heroAccent:collectionHeroAccent(heroSamples,colors.primary.map(v=>v/255))};
    if(ambientPalette.size>200)ambientPalette.clear();
    ambientPalette.set(key,colors);
    return colors;
  }
  const size=10, canvas=document.createElement('canvas');
  canvas.width=canvas.height=size;
  const context=canvas.getContext('2d',{willReadFrequently:true});
  let collectionCrop;
  if(collectionAspect){
    const w=image.naturalWidth,h=image.naturalHeight,aspect=collectionAspect/100;
    const visibleWidth=Math.min(w,h*aspect),visibleHeight=Math.min(h,w/aspect);
    const x=(w-visibleWidth)/2,y=(h-visibleHeight)/2;
    context.drawImage(image,x,y+visibleHeight*.78,visibleWidth,visibleHeight*.22,0,0,size,size);
    collectionCrop=[x,y,visibleWidth,visibleHeight];
  }else context.drawImage(image,0,0,size,size);
  // 有些 CDN（汽水 p3-luna.douyinpic.com）不返回 CORS 头，canvas 一旦 getImageData 就抛
  // SecurityError；这时改用原生下载+解码的像素样本（16×16），后面所有算法保持不变。
  let data, heroSamples, flowEdges=null;
  try {
    data=context.getImageData(0,0,size,size).data;
  } catch (canvasError) {
    const sample=await native('imageSamples',{url,size:16});
    const grid=sample?.data||[];
    const edge=sample?.w||16;
    heroSamples=grid;
    const rowBytes=edge*4, startRow=Math.max(0,Math.floor(edge*0.78));
    data=grid.slice(startRow*rowBytes);
    {
      let colors=collectionEdgeColors(data,style==='gradientDimmed');
      if(style==='gradientFlow'){
        flowEdges=collectionFlowEdges(heroSamples,edge,COLLECTION_FALLBACK.primary);
        colors={...collectionEdgeColors(flowEdges.flat().flatMap(rgb=>[...rgb,255])),flowEdges};
      }
      colors={...colors,heroAccent:collectionHeroAccent(heroSamples,colors.primary.map(v=>v/255))};
      if(ambientPalette.size>200)ambientPalette.clear();
      ambientPalette.set(key,colors);
      return colors;
    }
  }
  if(collectionAspect){
    context.clearRect(0,0,size,size);
    context.drawImage(image,collectionCrop[0],collectionCrop[1],collectionCrop[2],collectionCrop[3],0,0,size,size);
    const heroSamples2=context.getImageData(0,0,size,size).data;
    heroSamples=heroSamples2;
    // 有些封面是「透明 PNG」（只有主体有像素，底边整条全透明），按底边采样会拿到空权重、
    // 退回灰底，页面就成了灰的；这种改用整张图的采样。
    const opaqueFraction=d=>{let n=0;for(let i=3;i<d.length;i+=4)if(d[i]>26)n++;return n/(d.length/4);};
    let colors=collectionEdgeColors(data,style==='gradientDimmed');
    if(opaqueFraction(data)===0)colors=collectionEdgeColors(heroSamples,style==='gradientDimmed');
    if(style==='gradientFlow'){
      const edgeSize=32;
      canvas.width=canvas.height=edgeSize;
      context.drawImage(image,collectionCrop[0],collectionCrop[1],collectionCrop[2],collectionCrop[3],0,0,edgeSize,edgeSize);
      flowEdges=collectionFlowEdges(context.getImageData(0,0,edgeSize,edgeSize).data,edgeSize,COLLECTION_FALLBACK.primary);
      colors={...collectionEdgeColors(flowEdges.flat().flatMap(rgb=>[...rgb,255])),flowEdges};
    }
    colors={...colors,heroAccent:collectionHeroAccent(heroSamples,colors.primary.map(v=>v/255))};
    if(ambientPalette.size>200)ambientPalette.clear();
    ambientPalette.set(key,colors);
    return colors;
  }
  let sinSum=0,cosSum=0,satSum=0,brightSum=0,weightSum=0;
  for(let i=0;i<data.length;i+=4){
    const a=data[i+3]/255;
    if(a<=0.1)continue;
    const r=data[i]/255,g=data[i+1]/255,bv=data[i+2]/255;
    const maxC=Math.max(r,g,bv),minC=Math.min(r,Math.min(g,bv)),delta=maxC-minC;
    const sat=maxC===0?0:delta/maxC;
    const bright=maxC;
    let hue=0;
    if(delta>0.00001){
      if(r===maxC)hue=(g-bv)/delta;
      else if(g===maxC)hue=2+(bv-r)/delta;
      else hue=4+(r-g)/delta;
      hue/=6;
      if(hue<0)hue+=1;
    }
    const weight=Math.max(sat*(1-Math.abs(bright-0.55)),0.01);
    const angle=hue*2*Math.PI;
    sinSum+=Math.sin(angle)*weight;
    cosSum+=Math.cos(angle)*weight;
    satSum+=sat*weight;
    brightSum+=bright*weight;
    weightSum+=weight;
  }
  if(!weightSum)return AMBIENT_FALLBACK;
  let hue=Math.atan2(sinSum,cosSum)/(2*Math.PI);
  if(hue<0)hue+=1;
  const saturation=Math.min(satSum/weightSum*1.15,0.72);
  const brightness=brightSum/weightSum;
  const primary=hsbToRGB(hue,saturation,Math.min(Math.max(brightness,0.32),0.5));
  const secondary=hsbToRGB((hue+0.06)%1,Math.min(saturation*1.1,0.8),Math.min(Math.max(brightness*0.5,0.12),0.26));
  const colors={primary,secondary};
  if(ambientPalette.size>200)ambientPalette.clear();
  ambientPalette.set(key,colors);
  return colors;
}
function collectionFlowEdges(data,size,fallback){
  // Top/right/bottom/left, each in screen order so the field stays anchored to the crop.
  return Array.from({length:4},(_,edge)=>Array.from({length:8},(_,part)=>{
    const sums=[0,0,0];let alpha=0;
    for(let i=part*size/8;i<(part+1)*size/8;i++)for(let j=0;j<Math.max(1,size/16);j++){
      const x=edge===1?size-1-j:edge===3?j:i,y=edge===0?j:edge===2?size-1-j:i;
      const k=(y*size+x)*4,a=data[k+3];
      if(a<=25)continue;
      for(let c=0;c<3;c++)sums[c]+=data[k+c]*a;
      alpha+=a;
    }
    return alpha?sums.map(sum=>sum/alpha):fallback;
  }));
}
function collectionFlowColor(edges,u,v,isLight){
  const clamp=x=>Math.max(0,Math.min(1,x));
  const outward=[-v,u-1,v-1,-u],outside=outward.some(d=>d>0);
  const rgb=[0,0,0];let total=0;
  for(let edge=0;edge<4;edge++){
    // Outside the cover, only the facing edge(s) contribute; two edges meet at a corner.
    const d=outward[edge],weight=outside?Math.max(0,d):1/(.035-d)**3;
    if(!weight)continue;
    const along=edge%2?v:u,drift=along>0&&along<1?1-Math.exp(-Math.max(0,d)*.85):0;
    const t=clamp(along+drift*(.21*Math.sin(7.5*drift+along*2.4)+(edge%2?.08:-.08)));
    const index=Math.max(0,Math.min(edges[edge].length-1,t*edges[edge].length-.5)),lo=Math.floor(index),hi=Math.min(lo+1,edges[edge].length-1);
    const fraction=index-lo,blend=fraction*fraction*(3-2*fraction);
    for(let c=0;c<3;c++)rgb[c]+=(edges[edge][lo][c]*(1-blend)+edges[edge][hi][c]*blend)*weight;
    total+=weight;
  }
  const linear=rgb.map(value=>{const s=value/(total*255);return s<=.04045?s/12.92:((s+.055)/1.055)**2.4;});
  const light=.2126*linear[0]+.7152*linear[1]+.0722*linear[2];
  const lift=isLight&&light<.37?(.37-light)/(1-light):0,scale=!isLight&&light>.14?.14/light:1;
  return linear.map(value=>{const x=value*scale*(1-lift)+lift;return Math.round(255*(x<=.0031308?12.92*x:1.055*x**(1/2.4)-.055));});
}
function collectionEdgeColors(data,dimmed=false){
  const sums=[0,0,0];let weight=0;
  for(let i=0;i<data.length;i+=4){
    const a=data[i+3]/255;if(a<=.1)continue;
    for(let channel=0;channel<3;channel++)sums[channel]+=data[i+channel]*a;
    weight+=255*a;
  }
  if(!weight)return COLLECTION_FALLBACK;
  const edge=sums.map(v=>v/weight);
  if(dimmed){
    const peak=Math.max(...edge),scale=peak>.40?.40/peak:1,lift=Math.max(0,.12-peak);
    return {primary:edge.map(v=>Math.round((v*scale+lift)*255)),
            secondary:edge.map(v=>Math.round((.68+v*.32)*255)),isLight:false};
  }
  const base=collectionLuminance(edge),isLight=base>.179,ink=isLight?0:1;
  const tint=edge.map(v=>v*.18+ink*.82),light=collectionLuminance(tint);
  const contrast=(Math.max(base,light)+.05)/(Math.min(base,light)+.05);
  return {primary:edge.map(v=>Math.round(v*255)),
          secondary:(contrast>=4.55?tint:[ink,ink,ink]).map(v=>Math.round(v*255)),isLight};
}
function collectionLuminance(rgb){
  return rgb.map(v=>v<=.04045?v/12.92:((v+.055)/1.055)**2.4)
    .reduce((sum,v,i)=>sum+v*[.2126,.7152,.0722][i],0);
}
function collectionHeroAccent(data,background){
  // Ignore near-neutral pixels; keep as much cover color as the large-title/icon contrast allows.
  const sums=[0,0,0];let weight=0;
  for(let i=0;i<data.length;i+=4){
    const alpha=data[i+3]/255;
    if(alpha<=.1)continue;
    const rgb=[data[i]/255,data[i+1]/255,data[i+2]/255];
    const chroma=Math.max(...rgb)-Math.min(...rgb);
    if(chroma<.08)continue;
    const w=alpha*chroma*chroma;
    for(let c=0;c<3;c++)sums[c]+=rgb[c]*w;
    weight+=w;
  }
  if(!weight)return null;
  const seed=sums.map(v=>v/weight),base=collectionLuminance(background),ink=base>.179?0:1;
  const tint=t=>seed.map(v=>Math.round((ink*(1-t)+v*t)*255));
  let low=0,high=.85;
  for(let i=0;i<10;i++){
    const mid=(low+high)/2,light=collectionLuminance(tint(mid).map(v=>v/255));
    if((Math.max(base,light)+.05)/(Math.min(base,light)+.05)>=3.65)low=mid;
    else high=mid;
  }
  return tint(low);
}

export {AMBIENT_FALLBACK,COLLECTION_FALLBACK,ambientArtworkURL,ambientPalette,ambientPaletteFor,collectionFlowColor,collectionPaletteKey};
