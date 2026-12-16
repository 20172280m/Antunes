import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
import {rankForLibrary} from '../../android/app/src/main/assets/track-matching.mjs';

const original={id:1,name:'示例',artist:'甲',duration:180000,platform:'qq'};
const candidate={...original,id:2,platform:'netease'};
const rank=(...rows)=>rankForLibrary(original,rows);

test('reject an unrelated sole result even with same duration',()=>{
  assert.equal(rank({...candidate,name:'另一首'}).status,'notFound');
  assert.equal(rank({...candidate,artist:'乙'}).status,'notFound');
  assert.equal(rank({...candidate,duration:220000}).status,'notFound');
});
test('ask before deciding among different recordings or uncertain metadata',()=>{
  assert.equal(rank(candidate,{...candidate,id:3,name:'示例 (Live)'}).status,'multiple');
  assert.equal(rank({...candidate,artist:''}).status,'multiple');
  assert.equal(rank({...candidate,name:'示例 (Live)'}).status,'multiple');
});
test('copyright and price are separate',()=>{
  assert.equal(rank({...candidate,fee:4}).status,'unique');
  assert.equal(rank({...candidate,noCopyright:true}).status,'noCopyright');
});
const app=readFileSync(new URL('../../android/app/src/main/assets/app.js',import.meta.url),'utf8');
function section(start,end){
  const i=app.indexOf(start),j=app.indexOf(end,i);
  assert(i>=0&&j>i);
  return app.slice(i,j);
}
function library(){
  const env=vm.createContext({
    read:(_,fallback)=>{try{return JSON.parse(env.raw)??fallback;}catch{return fallback;}},
    localStorage:{getItem:()=>env.raw??null,setItem:(_,value)=>{if(env.full)throw new Error();env.raw=value;}},
    tabViewCache:new Map(),toast(){},trackOriginPlatform:t=>t.platform
  });
  vm.runInContext(section('function readLocalPlaylists','function newLocalPlaylistModal'),env);
  return env;
}
test('no false success on quota error and no overwrite on invalid JSON',()=>{
  const lib=library();
  lib.full=true;
  assert.equal(lib.createLocalPlaylist('测试'),null);
  lib.full=false;
  const list=lib.createLocalPlaylist('测试',[original,original],'说明');
  assert.equal(list.tracks.length,1);
  assert.equal(list.description,'说明');
  const saved=lib.raw;
  lib.full=true;
  assert.equal(lib.addTracksToLocalPlaylist(list.id,[candidate]),false);
  assert.equal(lib.raw,saved);
  lib.full=false;
  assert.equal(lib.addTracksToLocalPlaylist(list.id,[candidate,candidate]),1);
  assert.equal(lib.addTracksToLocalPlaylist(list.id,[candidate]),0);
  lib.raw='{';
  assert.equal(lib.createLocalPlaylist('测试'),null);
  assert.equal(lib.raw,'{');
});
test('likes map to the target ID without confusing unrelated platform IDs',async()=>{
  const lib=library();
  Object.assign(lib,{liked:new Set(),sessionGeneration:1,loggedIn:true,isQQMode:()=>false,
    isExtraMode:()=>false,activePlatform:()=>'netease',platformShortName:p=>p,
    syncHeart(){},updateNowPlaying(){},api:async()=>{},resolveTrackForTargetPlatform:async()=>rank(candidate)});
  vm.runInContext(section('const likeTargets=','async function subscribe('),lib);
  await lib.likeTrack(original);
  assert(lib.liked.has(candidate.id));
  assert(lib.isTrackLiked(original));
  assert(!lib.isTrackLiked({...original,platform:'kugou'}));
  await lib.likeTrack(original,true);
  assert(lib.isTrackLiked(original));
  await lib.likeTrack(original);
  assert(!lib.isTrackLiked(original));
  lib.resolveTrackForTargetPlatform=async()=>{lib.sessionGeneration++;return rank(candidate);};
  await lib.likeTrack(original);
  assert.equal(lib.liked.size,0);
});
