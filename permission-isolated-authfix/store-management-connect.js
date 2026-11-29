'use strict';
const scopeUI=mountStoreManagementUI(document.getElementById('store-scope'),rpc);
el('staff').addEventListener('change',()=>scopeUI.clear());
el('reload').addEventListener('click',()=>scopeUI.clear());
el('store-scope-load').addEventListener('click',()=>{if(token&&!ui.isBusy())scopeUI.load(el('staff').value);});
