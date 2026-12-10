-- Detailed auction searches keep commodity price tiers and item buyouts separate.
-- Publish the new snapshot only after every item has been read.
local listener
function WritHelperStartCrateScan(ids, active, progress, finish, failed)
  local ah=C_AuctionHouse
  if not ah then return false end
  for _,method in ipairs({'MakeItemKey','SendSearchQuery','GetItemKeyInfo','GetItemSearchResultInfo',
    'GetNumItemSearchResults','HasFullItemSearchResults','RequestMoreItemSearchResults',
    'GetCommoditySearchResultInfo','GetNumCommoditySearchResults','HasFullCommoditySearchResults',
    'RequestMoreCommoditySearchResults'}) do
    if type(ah[method])~='function' then return false end
  end
  local queue={}
  for id in pairs(ids) do queue[#queue+1]=id end
  table.sort(queue)
  local snapshot={crates=true,lots={},commodities={},unknown=0}
  local index,page,waiting,deadline=1,false,false,GetTime()+30
  listener=listener or CreateFrame('Frame')
  local function close()
    listener:UnregisterAllEvents()
    listener:SetScript('OnEvent',nil)
    listener:SetScript('OnUpdate',nil)
  end
  local function abort(reason)
    close()
    failed(reason)
  end
  local key
  local retried=false
  local function advance()
    progress(index,#queue)
    index=index+1
    if index>#queue then
      close()
      if snapshot.unknown==#queue then failed(WritHelperTranslate('Аукцион не ответил. Повторите сканирование.')); return end
      snapshot.time=time()
      finish(snapshot)
    else
      retried=false; page=false; waiting=false; deadline=GetTime()+30
    end
  end
  local function request()
    if not active() then close(); return end
    if GetTime()>deadline then
      if retried then snapshot.unknown=snapshot.unknown+1; advance(); return end
      retried=true; waiting=false; page=false; deadline=GetTime()+30
    end
    if waiting or (ah.IsThrottledMessageSystemReady and not ah.IsThrottledMessageSystemReady()) then return end
    local id=queue[index]
    key=ah.MakeItemKey(id)
    local info=ah.GetItemKeyInfo(key)
    if not info then
      if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
      return
    end
    waiting=true
    if page then
      if snapshot.commodities[id] then ah.RequestMoreCommoditySearchResults(id)
      else ah.RequestMoreItemSearchResults(key) end
    else
      ah.SendSearchQuery(key,{},false)
    end
  end
  local function receive(event,arg)
    if not active() then close(); return end
    local commodity=type(arg)=='number'
    local id=commodity and arg or (type(arg)=='table' and arg.itemID)
    if not waiting or id~=queue[index] then return end
    snapshot.commodities[id]=commodity or nil
    local target=commodity and id or arg
    local full=commodity and ah.HasFullCommoditySearchResults or ah.HasFullItemSearchResults
    if not full(target) then
      page=true; waiting=false
      return
    end
    local count=commodity and ah.GetNumCommoditySearchResults or ah.GetNumItemSearchResults
    local get=commodity and ah.GetCommoditySearchResultInfo or ah.GetItemSearchResultInfo
    local lots={}
    for i=1,count(target) do
      local r=get(target,i)
      if not r then error('Missing auction result') end
      if not r.containsOwnerItem and not r.containsAccountItem then
        local qty=r.quantity or 1
        local price=commodity and r.unitPrice and r.unitPrice*qty or r.buyoutAmount
        if price and price>0 and qty>0 then lots[#lots+1]={qty,price} end
      end
    end
    if commodity then table.sort(lots,function(a,b) return a[2]/a[1]<b[2]/b[1] end) end
    snapshot.lots[id]=lots
    advance()
  end
  for _,event in ipairs({'ITEM_SEARCH_RESULTS_UPDATED','COMMODITY_SEARCH_RESULTS_UPDATED',
    'ITEM_SEARCH_RESULTS_ADDED','COMMODITY_SEARCH_RESULTS_ADDED'}) do
    pcall(listener.RegisterEvent,listener,event)
  end
  listener:SetScript('OnEvent',function(_,event,arg)
    local ok,err=pcall(receive,event,arg)
    if not ok then abort(tostring(err)) end
  end)
  local elapsed=0
  listener:SetScript('OnUpdate',function(_,delta)
    elapsed=elapsed+delta
    if elapsed<0.25 then return end
    elapsed=0
    local ok,err=pcall(request)
    if not ok then abort(tostring(err)) end
  end)
  return true
end
