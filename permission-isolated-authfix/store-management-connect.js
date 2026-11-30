'use strict';
const scopePanel=el('store-scope-panel');
const scopeUI=mountStoreManagementUI(el('store-scope'),rpc,{
 onBusy:value=>ui.setExternalBusy(value),
 canLoad:id=>{const c=ui.context();return !!token&&c.actor?.role==='super_admin'&&c.target?.role==='store_admin'&&c.target.id===id;}
});
let scopeTarget=null;
ui.subscribe(c=>{
 const visible=!!token&&c.actor?.role==='super_admin'&&c.target?.role==='store_admin';
 scopePanel.hidden=!visible;
 el('store-scope-load').disabled=!visible||c.busy;
 if(!visible||scopeTarget!==c.target.id){scopeUI.clear();scopeTarget=visible?c.target.id:null;}
});
el('store-scope-load').addEventListener('click',()=>{if(token&&!ui.isBusy())scopeUI.load(el('staff').value);});
