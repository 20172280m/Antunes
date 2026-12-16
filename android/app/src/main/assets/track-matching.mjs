function aggNormKey(raw){
  return String(raw||'').normalize('NFKC').toLowerCase()
    .replace(/[（(\[【][^）)\]】]*[）)\]】]/g,' ')
    .replace(/\s*[-–—]\s*(?:live|remaster(?:ed)?(?:\s*\d*)?|acoustic|ver\.?|version|专辑版|现场版).*$/i,'')
    .replace(/[\s\p{P}\p{S}]+/gu,'');
}
function aggRawArtists(item){
  const list=Array.isArray(item?.ar)?item.ar:(Array.isArray(item?.artists)?item.artists:[]);
  const txt=list.length?list.map(a=>typeof a==='string'?a:a?.name||'').join('/'):(item?.artist?.name||item?.artistName||item?.artist||'');
  return String(txt||'').split(/[、/,，;；&]+/).map(x=>x.normalize('NFKC').toLowerCase().replace(/\s+/g,'')).filter(Boolean);
}
function aggTrackDurationMs(t){
  let d=Number(t?.dt||t?.duration||t?.timelen||0);
  if(d>0&&d<6000)d*=1000;
  return d;
}
function aggSameSong(a,b){
  if(aggNormKey(a?.name)!==aggNormKey(b?.name))return false;
  const edA=/live|现场|伴奏|纯音乐|remix|dj|翻唱|cover/i.exec(String(a?.name||''))?.[0]?.toLowerCase()||'';
  const edB=/live|现场|伴奏|纯音乐|remix|dj|翻唱|cover/i.exec(String(b?.name||''))?.[0]?.toLowerCase()||'';
  if(edA!==edB)return false;
  const artA=aggRawArtists(a),artB=aggRawArtists(b);
  if(artA.length&&artB.length&&!artA.some(x=>artB.includes(x)))return false;
  const da=aggTrackDurationMs(a),db=aggTrackDurationMs(b);
  if(da>0&&db>0&&Math.abs(da-db)>3500)return false;
  return true;
}
function aggMergeRank(hits,kind,priorityOrder){
  if(kind===1000){
    return hits.slice().sort((a,b)=>a.rank!==b.rank?a.rank-b.rank:priorityOrder.indexOf(a.platform)-priorityOrder.indexOf(b.platform)).map(h=>h.item);
  }
  const groups=[],buckets=new Map();
  const keyOf=item=>aggNormKey(item?.name);
  const same=(a,b)=>{
    if(kind===1)return aggSameSong(a,b);
    if(keyOf(a)!==keyOf(b))return false;
    if(kind===10){const artA=aggRawArtists(a),artB=aggRawArtists(b);if(artA.length&&artB.length&&!artA.some(x=>artB.includes(x)))return false;}
    return true;
  };
  const prefer=(cand,rep)=>{
    if(kind===1){
      const ca=!cand?.noCopyright,ra=!rep?.noCopyright;
      if(ca!==ra)return ca;
    }
    const cc=!!(cand?.coverImgUrl||cand?.picUrl||cand?.coverUrl||cand?.al?.picUrl);
    const rc=!!(rep?.coverImgUrl||rep?.picUrl||rep?.coverUrl||rep?.al?.picUrl);
    return cc&&!rc;
  };
  for(const hit of hits){
    const k=keyOf(hit.item);
    let matched=null;
    if(k&&buckets.has(k)){
      for(const idx of buckets.get(k)){if(same(groups[idx].seed.item,hit.item)){matched=groups[idx];break;}}
    }
    if(matched){
      const prev=matched.best.get(hit.platform);
      if(!prev||hit.rank<prev.rank)matched.best.set(hit.platform,hit);
      if(prefer(hit.item,matched.rep.item)||(!prefer(matched.rep.item,hit.item)&&priorityOrder.indexOf(hit.platform)<priorityOrder.indexOf(matched.rep.platform))){
        matched.rep=hit;
      }
    }else{
      const g={seed:hit,best:new Map([[hit.platform,hit]]),rep:hit};
      groups.push(g);
      if(k){if(!buckets.has(k))buckets.set(k,[]);buckets.get(k).push(groups.length-1);}
    }
  }
  return groups.map(g=>{
    let rrf=0,bestRank=1e9;
    for(const h of g.best.values()){rrf+=1/(10+h.rank+1);if(h.rank<bestRank)bestRank=h.rank;}
    return {rrf,bestRank,item:g.rep.item};
  }).sort((a,b)=>Math.abs(a.rrf-b.rrf)>1e-9?b.rrf-a.rrf:a.bestRank-b.bestRank).map(x=>x.item);
}

// Keep search ranking separate from the decision to write to a user's library.
function rankForLibrary(source,hits){
  const title=aggNormKey(source?.name),artists=aggRawArtists(source);
  const ranked=[];
  let blocked=false;
  for(const item of hits){
    if(!title||title!==aggNormKey(item.name))continue;
    const names=aggRawArtists(item);
    const shared=artists.some(a=>names.includes(a));
    if(artists.length&&names.length&&!shared)continue;
    const a=aggTrackDurationMs(source),b=aggTrackDurationMs(item);
    const delta=a&&b?Math.abs(a-b):null;
    if(delta!==null&&delta>10000)continue;
    if(item.noCopyright){blocked=true;continue;}
    const exact=aggSameSong(source,item);
    ranked.push({item,auto:shared&&exact,score:(shared?2:0)+(exact?1:0)});
  }
  if(!ranked.length)return {status:blocked?'noCopyright':'notFound'};
  if(ranked.length===1&&ranked[0].auto)return {status:'unique',track:ranked[0].item};
  return {status:'multiple',candidates:ranked.sort((a,b)=>b.score-a.score).slice(0,8).map(x=>x.item)};
}
export {aggNormKey,aggRawArtists,aggTrackDurationMs,aggSameSong,aggMergeRank,rankForLibrary};
