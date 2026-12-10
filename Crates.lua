local L = WritHelperTranslate

-- WoW's string.lower may only fold ASCII on some clients.
local upper = "АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ"
local lower = "абвгдеёжзийклмнопрстуфхцчшщъыьэюя"
local letters = {}
for i = 1, #upper, 2 do letters[upper:sub(i,i+1)] = lower:sub(i,i+1) end
local function fold(s)
  return (s:gsub("[A-Z]", string.lower):gsub("[\208\209][\128-\191]", letters))
end

-- Each candidate buys one empty crate and a complete bundle from this scan.
-- Owned inventory and historical addon quotes do not reduce its purchase price.
function WritHelperRankCrates(snapshot, cost)
  local pairs = {}
  for _,crate in ipairs(WritHelperCrates) do
    local cratePrice = cost(snapshot, crate.id, 1)
    for _,bundle in ipairs(crate.bundles) do
      local materialPrice = cost(snapshot, bundle[1], bundle[2])
      pairs[#pairs+1] = {crate=crate, item=bundle[1], count=bundle[2],
        cratePrice=cratePrice, materialPrice=materialPrice,
        total=cratePrice and materialPrice and cratePrice+materialPrice}
    end
  end
  table.sort(pairs,function(a,b)
    local left,right=a.total or math.huge,b.total or math.huge
    if left~=right then return left<right end
    if a.crate.id~=b.crate.id then return a.crate.id<b.crate.id end
    return a.item<b.item
  end)
  return pairs
end

function WritHelperCreateCratePanel(parent, api)
  local panel = CreateFrame('Frame', nil, parent)
  panel:SetPoint('TOPLEFT', 16, -72)
  panel:SetPoint('BOTTOMRIGHT', -16, 26)
  panel:Hide()

  local label = panel:CreateFontString(nil, 'OVERLAY', 'GameFontNormal')
  label:SetPoint('TOPLEFT', 0, -6)
  label:SetText(L('Ящик или предмет'))
  local search = CreateFrame('EditBox', nil, panel, 'InputBoxTemplate')
  search:SetSize(245, 24)
  search:SetPoint('LEFT', label, 'RIGHT', 12, 0)
  search:SetAutoFocus(false)
  search:SetScript('OnEscapePressed', search.ClearFocus)
  search:SetScript('OnEnterPressed', search.ClearFocus)

  local camp = panel:CreateFontString(nil, 'OVERLAY', 'GameFontHighlight')
  camp:SetPoint('TOPLEFT', 0, -34)
  local hint = panel:CreateFontString(nil, 'OVERLAY', 'GameFontHighlightSmall')
  hint:SetPoint('TOPLEFT', 0, -56)
  local scroll = CreateFrame('ScrollFrame', 'WritHelperCrateScroll', panel, 'UIPanelScrollFrameTemplate')
  scroll:SetPoint('TOPLEFT', 0, -82)
  scroll:SetPoint('BOTTOMRIGHT', -21, 0)
  local list = CreateFrame('Frame', nil, scroll)
  list:SetSize(710, 1)
  scroll:SetScrollChild(list)
  local rows = {}
  local function itemButton(parent,x,width)
    local b=CreateFrame('Button',nil,parent)
    b:SetSize(width,24)
    b:SetPoint('TOPLEFT',x,-2)
    b:SetHighlightTexture('Interface\\QuestFrame\\UI-QuestTitleHighlight')
    local t=b:CreateFontString(nil,'OVERLAY','GameFontHighlight')
    t:SetAllPoints(); t:SetJustifyH('LEFT'); t:SetWordWrap(false)
    b.label=t
    b:SetScript('OnClick',function(self) api.search(self.itemID,true) end)
    b:SetScript('OnEnter',function(self)
      GameTooltip:SetOwner(self,'ANCHOR_RIGHT')
      GameTooltip:SetItemByID(self.itemID)
      local recipe=api.recipe(self.itemID)
      if recipe then
        local crafts=math.ceil(self.need/(recipe.makes or 1))
        for _,r in ipairs(recipe.reagents) do
          GameTooltip:AddLine((api.name(r.id) or ('#'..r.id))..' × '..(r.count*crafts))
        end
      end
      GameTooltip:Show()
    end)
    b:SetScript('OnLeave',function() GameTooltip:Hide() end)
    return b
  end

  local function getRow(index)
    if rows[index] then return rows[index] end
    local r=CreateFrame('Frame',nil,list)
    r:SetSize(710,50); r:SetPoint('TOPLEFT',0,-(index-1)*50)
    r.box=itemButton(r,0,270); r.material=itemButton(r,277,270)
    r.total=r:CreateFontString(nil,'OVERLAY','GameFontNormal')
    r.total:SetPoint('TOPRIGHT',-2,-6)
    r.detail=r:CreateFontString(nil,'OVERLAY','GameFontHighlightSmall')
    r.detail:SetPoint('TOPLEFT',0,-28)
    rows[index]=r
    return r
  end

  local function matches(query, id, name)
    return fold(name):find(query, 1, true) or tostring(id)==query
  end
  local previous, ranked
  function panel:Refresh()
    if not self:IsVisible() then return end
    local side=UnitFactionGroup('player')
    local location=side=='Alliance' and L('Красногорье · Marcy Baker ≈ 9.6, 71.0')
      or side=='Horde' and L('Степи · Dokimi ≈ 50.0, 29.3')
    camp:SetText(location and (L('Сдача')..' · '..location) or '')
    local snapshot=WritHelperDB.snapshot
    local exact=WritHelperDB.crateSnapshot
    if exact and (not snapshot or not snapshot.crates or snapshot.approximate or exact.time>=snapshot.time) then snapshot=exact end
    if not ranked or snapshot~=previous then
      ranked=WritHelperRankCrates(snapshot,api.cost)
      previous=snapshot
    end
    local query=fold(search:GetText()):match('^%s*(.-)%s*$')
    local used,priced=0,0
    for _,pair in ipairs(ranked) do
      local id=pair.crate.id
      local box=api.name(id) or ('#'..id)
      local mat=api.name(pair.item) or ('#'..pair.item)
      if matches(query,id,box) or matches(query,pair.item,mat) then
        used=used+1
        if pair.total then priced=priced+1 end
        local r=getRow(used)
        r.box.itemID=id; r.box.need=1; r.box.label:SetText(box)
        r.material.itemID=pair.item; r.material.need=pair.count
        r.material.label:SetText(mat..' × '..pair.count)
        local estimate=(snapshot and snapshot.approximate) and '≈ ' or ''
        r.total:SetText(pair.total and ((priced==1 and '|cff55ee77' or '')..estimate..api.money(pair.total,13)..'|r') or '—')
        local function amount(value) return value and (estimate..api.money(value,11)) or '—' end
        r.detail:SetText(L('Ящик')..' '..amount(pair.cratePrice)..'   +   '..L('Комплект')..' '..amount(pair.materialPrice)
          ..'     ·     '..(pair.crate.estimated and '≈' or '')..pair.crate.favor..' '..L('торг. обяз.')..'     ·     '..L('Ур.')..pair.crate.level)
        r:Show()
      end
    end
    for i=used+1,#rows do rows[i]:Hide() end
    list:SetHeight(math.max(1,used*50))
    local message
    if used==0 then message=L('Совпадений нет. Введите название или ID предмета.')
    elseif not snapshot or not snapshot.crates then message=L('Просканируйте аукцион, чтобы сравнить полную цену пар.')
    elseif priced==0 then message=L('Для покупки пары не хватает лотов. Ниже варианты наполнения.')
    elseif snapshot.approximate then message=L('Оценка по минимальной цене за штуку. Для точной суммы нужен полный скан.')
    else message=L('По возрастанию цены за ящик и весь комплект. Нажмите на предмет для поиска.') end
    if snapshot and snapshot.crates and ((snapshot.unknown or 0)>0 or snapshot.updatedDuringRead) then
      message=L('Неполный снимок. Пары отсортированы по найденным ценам.')
    end
    if snapshot and snapshot.crates and snapshot.time then message=message..'  '..date('%d.%m %H:%M',snapshot.time) end
    hint:SetText(message)
  end

  search:SetScript('OnTextChanged',function() scroll:SetVerticalScroll(0); panel:Refresh() end)
  panel:SetScript('OnHide',function() search:ClearFocus() end)
  panel:SetScript('OnShow',panel.Refresh)
  panel:RegisterEvent('GET_ITEM_INFO_RECEIVED')
  panel:SetScript('OnEvent',function(self, _, id, success)
    if not success or not api.ids[id] or not self:IsVisible() or self.pending then return end
    self.pending = true
    C_Timer.After(0.1,function() self.pending = false; self:Refresh() end)
  end)
  return panel
end
