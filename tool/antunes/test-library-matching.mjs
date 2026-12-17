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
  Object.assign(lib,{supportsAccountSwitching:false,tabViewCache:new Map(),liked:new Set(),sessionGeneration:1,loggedIn:true,isQQMode:()=>false,
    isExtraMode:()=>false,activePlatform:()=>'netease',platformShortName:p=>p,
    syncHeart(){},updateNowPlaying(){},api:async()=>{},resolveTrackForTargetPlatform:async()=>rank(candidate)});
  vm.runInContext('let otherAccountPlaylistsCache,allLikedCache,allLikedPending,allLikedGeneration=0;'+section('const likeTargets=','async function subscribe('),lib);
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
test('favorite chooser excludes expired accounts and writes only the matched destination',async()=>{
  const lib=library(), writes=[];
  const target={id:'42',platform:'netease'};
  let choices;
  Object.assign(lib,{supportsAccountSwitching:true,liked:new Set(),sessionGeneration:1,
    activePlatform:()=>'qq',platformShortName:p=>p,route:{kind:'home'},ALL_LIKED_PLAYLIST_ID:'all',
    menu:(_,rows)=>{choices=rows;},
    native:async(method,data)=>{
      if(method==='listAccounts')return [{id:'1',platform:'qq',active:true},target,{id:'2',platform:'qq',sessionExpired:true}];
      writes.push({method,data});
    },
    resolveTrackForTargetPlatform:async(t,p)=>{assert.equal(t,original);assert.equal(p,target.platform);return rank(candidate);}
  });
  vm.runInContext('let otherAccountPlaylistsCache,allLikedCache,allLikedPending,allLikedGeneration=0;'+section('const likeTargets=','async function subscribe('),lib);
  lib.tabViewCache.set('library',true);
  await lib.likeTrack(original);
  assert.equal(choices.length,2);
  assert.equal(writes.length,0);
  choices[1][2]();
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(writes.length,1);
  const [{method,data}]=writes;
  assert.equal(method,'otherAccountPlaylistTracks');
  assert.equal(data.accountId,target.id);
  assert.equal(data.platform,target.platform);
  assert.equal(data.playlist.favoriteTarget,true);
  assert.deepEqual([...data.songIds],[candidate.id]);
  assert.equal(lib.liked.size,0);
  assert(!lib.tabViewCache.has('library'));
});
