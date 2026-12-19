import assert from "node:assert/strict";
import test from "node:test";
import {JSDOM} from "jsdom";
import {DocumentRuntime} from "../../SafariWebExtension/Resources/src/runtime.ts";
import {evaluate} from "../../Experiments/PreferenceContracts/Web/src/resolver.ts";
import {loadRuntime} from "./runtime-helpers.mjs";

const identity = (overrides = {}) => ({authorized:true,tab:1,frame:0,document:"doc-1",generation:1,privateContext:"regular",...overrides});

function setup(t, options = {}) {
    let local = identity();
    let disposed = 0;
    const window = new JSDOM("<!doctype html><html><head></head><body><p>runtime</p></body></html>", {pretendToBeVisual:true,runScripts:"outside-only"}).window;
    t.after(() => window.close());
    const renderer = loadRuntime(window);
    const configurations=[];
    const darkReader = {enable(theme,fixes){configurations.push({theme,fixes});},disable(){},auto() {}};
    const runtime = new DocumentRuntime({
        current: () => local,
        read: options.read ?? (async () => ({op:"render",source:"committed",url:"https://example.com/",saved:{revision:1,records:[]}})),
        resolve: snapshot => evaluate(snapshot),
        apply: (resolved, isCurrent) => {
            if (!isCurrent() || !resolved || resolved.error) throw new Error("unresolved");
            if (!resolved.appearance || resolved.error) throw new Error("unresolved appearance");
            const effect = renderer.createAppearanceEffect({document:window.document,renderer:darkReader,appearance:resolved.appearance,url:"https://example.com/",isCurrent});
            return {dispose(){disposed++;effect.dispose();}};
        },
        timeoutMs: options.timeoutMs ?? 20,
    });
    return {runtime, setIdentity(value){local=value;}, disposed:()=>disposed, configurations, window};
}

test("composes the canonical resolver and maintained renderer behind injected mock transport", async t => {
    const makeRead=link=>async()=>({op:"render",url:"https://example.com/",saved:{revision:1,records:[{scope:{kind:"host",host:"example.com"},fields:{theme:"ocean",link}}]}});
    const first=setup(t,{read:makeRead("#f00")});
    const second=setup(t,{read:makeRead("#00f")});
    assert.equal(await first.runtime.refresh(),true);
    assert.equal(await second.runtime.refresh(),true);
    assert.equal(first.configurations[0].theme.darkSchemeBackgroundColor,"#102030");
    assert.notDeepEqual(first.configurations[0],second.configurations[0]);
    assert.match(first.configurations[0].fixes.css,/#f00/);
    assert.match(second.configurations[0].fixes.css,/#00f/);
    first.runtime.disconnect();
    second.runtime.disconnect();
    assert.equal(first.disposed(),1);
    assert.equal(second.disposed(),1);
});

test("rejects replies after tab, frame, document, generation, or private-context changes", async t => {
    for (const change of [{tab:2},{frame:4},{document:"doc-2"},{generation:2},{privateContext:"private"}]) {
        let settle;
        const h=setup(t,{read:()=>new Promise(resolve=>{settle=resolve;})});
        const pending=h.runtime.refresh();
        h.setIdentity(identity(change));
        settle({op:"render",source:"committed",url:"https://example.com/",saved:{revision:1,records:[]}});
        assert.equal(await pending,false);
        assert.equal(h.disposed(),0);
        h.runtime.disconnect();
    }
});

test("keeps separate runtime instances isolated across regular and private contexts", async t => {
    const regular=setup(t);
    const privatePage=setup(t);
    regular.setIdentity(identity({tab:10,privateContext:"regular"}));
    privatePage.setIdentity(identity({tab:10,privateContext:"private"}));
    assert.equal(await regular.runtime.refresh(),true);
    assert.equal(await privatePage.runtime.refresh(),true);
    regular.runtime.disconnect();
    assert.equal(regular.disposed(),1);
    assert.equal(privatePage.disposed(),0);
    privatePage.runtime.disconnect();
    assert.equal(privatePage.disposed(),1);
});

test("copies identity before a pending read so in-place navigation invalidates its reply", async t => {
    const local=identity();
    let settle;
    const h=setup(t,{read:()=>new Promise(resolve=>{settle=resolve;})});
    h.setIdentity(local);
    const pending=h.runtime.refresh();
    local.document="doc-2";
    local.generation++;
    settle({op:"render",source:"committed",url:"https://example.com/",saved:{revision:1,records:[]}});
    assert.equal(await pending,false);
    assert.equal(h.disposed(),0);
    h.runtime.disconnect();
});

test("one authority observation decides each current check and thrown reads fail closed", async () => {
    const local=identity();
    let observations=0;
    let authorizedReads=0;
    let settle;
    let disposed=0;
    const unstable=new Proxy(local,{get(target,key){
        if (key==="authorized" && ++authorizedReads===2) target.document="mutated-during-observation";
        return target[key];
    }});
    const runtime=new DocumentRuntime({
        current(){ observations++; return unstable; },
        read:()=>new Promise(resolve=>{settle=resolve;}),
        resolve:value=>value,
        apply(){throw new Error("denied authority must not render");},
    });
    const pending=runtime.refresh();
    settle({});
    assert.equal(await pending,false);
    assert.equal(observations,2);
    runtime.disconnect();
    const unavailable=new DocumentRuntime({current(){throw new Error("authority unavailable");},read:async()=>({}),resolve:value=>value,apply(){disposed++;return{dispose(){}};}});
    assert.equal(await unavailable.refresh(),false);
    assert.equal(disposed,0);
    unavailable.disconnect();
    let reads=0;
    const failsAfterStart=new DocumentRuntime({current(){if(++reads>1)throw new Error("authority lost");return local;},read:async()=>({}),resolve:value=>value,apply(){disposed++;return{dispose(){}};}});
    assert.equal(await failsAfterStart.refresh(),false);
    assert.equal(disposed,0);
    failsAfterStart.disconnect();
});

test("rejects missing or invalid tab, frame, document, generation, and private context", async t => {
    for (const invalid of [{tab:""},{tab:-1},{frame:NaN},{document:""},{generation:-1},{privateContext:""}]) {
        const h=setup(t);
        h.setIdentity(identity(invalid));
        assert.equal(await h.runtime.refresh(),false);
        h.runtime.disconnect();
    }
});

test("fails closed on denied or unavailable browser authority, resolver errors, transport errors, and timeout", async t => {
    for (const read of [async()=>{throw Error("native-error");},async()=>({op:"bad"}),()=>new Promise(()=>{})]) {
        const h=setup(t,{read,timeoutMs:5});
        assert.equal(await h.runtime.refresh(),false);
        h.runtime.disconnect();
    }
    const h=setup(t);
    h.setIdentity(identity({authorized:false}));
    assert.equal(await h.runtime.refresh(),false);
    h.runtime.disconnect();
    const unknown=setup(t);
    unknown.setIdentity(undefined);
    assert.equal(await unknown.runtime.refresh(),false);
    unknown.runtime.disconnect();
});

test("a newer evaluation and teardown retire the previous renderer lifetime", async t => {
    const h=setup(t);
    // One active lifetime is replaced before a second response is accepted.
    assert.equal(await h.runtime.refresh(),true);
    assert.equal(await h.runtime.refresh(),true);
    assert.equal(h.disposed(),1);
    h.runtime.disconnect();
    assert.equal(h.disposed(),2);
    assert.equal(await h.runtime.refresh(),false);
});

test("reentrant refresh during abort retirement prevents the older call from starting transport", async () => {
    let transportReads=0;
    let reenter;
    let resolveNew;
    const runtime=new DocumentRuntime({
        current(){return identity();},
        read(_identity,signal){
            transportReads++;
            if (transportReads===1) {
                return new Promise((_,reject)=>{
                    signal.addEventListener("abort",()=>{reenter=runtime.refresh();reject(new Error("superseded"));},{once:true});
                });
            }
            return new Promise((resolve,reject)=>{
                resolveNew=resolve;
                signal.addEventListener("abort",()=>reject(new Error("superseded")),{once:true});
            });
        },
        resolve:value=>value,
        apply:()=>({dispose(){}}),
        timeoutMs:5000,
    });
    const original=runtime.refresh();
    await Promise.resolve();
    const replacement=runtime.refresh();
    assert.equal(await original,false);
    assert.equal(await replacement,false);
    assert.equal(transportReads,2);
    resolveNew({});
    assert.equal(await reenter,true);
    assert.equal(transportReads,2);
    runtime.disconnect();
});

test("disconnect from current authority prevents the initial transport read", async () => {
    let transportReads=0;
    let runtime;
    runtime=new DocumentRuntime({
        current(){runtime.disconnect();return identity();},
        read:async()=>{transportReads++;return {};},
        resolve:value=>value,
        apply:()=>({dispose(){}}),
    });
    assert.equal(await runtime.refresh(),false);
    assert.equal(transportReads,0);
});

test("reentrant refresh from current authority prevents the older call from dispatching", async () => {
    let runtime;
    let calls=0;
    let transportReads=0;
    let nested;
    runtime=new DocumentRuntime({
        current(){
            calls++;
            if(calls===1) nested=runtime.refresh();
            return identity();
        },
        read:async()=>{transportReads++;return {};},
        resolve:value=>value,
        apply:()=>({dispose(){}}),
    });
    assert.equal(await runtime.refresh(),false);
    assert.equal(await nested,true);
    assert.equal(transportReads,1);
    runtime.disconnect();
});

test("reentrant disconnect during post-read authority check prevents resolution and rendering", async () => {
    let runtime;
    let readResolve;
    let resolveCalls=0;
    let applyCalls=0;
    let currentCalls=0;
    runtime=new DocumentRuntime({
        current(){currentCalls++;if(currentCalls===2)runtime.disconnect();return identity();},
        read:()=>new Promise(resolve=>{readResolve=resolve;}),
        resolve:value=>{resolveCalls++;return value;},
        apply:()=>{applyCalls++;return{dispose(){}};},
    });
    const pending=runtime.refresh();
    readResolve({});
    assert.equal(await pending,false);
    assert.equal(resolveCalls,0);
    assert.equal(applyCalls,0);
});

test("authority loss during effect creation is terminal for that request but a fresh request can recover", async () => {
    let authorityReads=0;
    let applyCalls=0;
    let disposed=0;
    const runtime=new DocumentRuntime({
        current(){
            authorityReads++;
            if(authorityReads===4) throw new Error("temporary authority failure");
            return identity();
        },
        read:async()=>({}),
        resolve:value=>value,
        apply(_value,isCurrent){
            applyCalls++;
            if(applyCalls===1) assert.equal(isCurrent(),false);
            return {dispose(){disposed++;}};
        },
    });
    assert.equal(await runtime.refresh(),false);
    assert.equal(applyCalls,1);
    assert.equal(disposed,1);
    assert.equal(await runtime.refresh(),true);
    assert.equal(applyCalls,2);
    runtime.disconnect();
    assert.equal(disposed,2);
});

test("disconnect stays closed when effect disposal reenters refresh", async () => {
    let runtime;
    let disposed=0;
    let reentrant;
    runtime=new DocumentRuntime({
        current:()=>identity(),
        read:async()=>({}),
        resolve:value=>value,
        apply:()=>({dispose(){disposed++;reentrant=runtime.refresh();}}),
    });
    assert.equal(await runtime.refresh(),true);
    runtime.disconnect();
    assert.equal(disposed,1);
    assert.equal(await reentrant,false);
    assert.equal(await runtime.refresh(),false);
});
