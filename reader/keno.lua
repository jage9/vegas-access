-- Keno's wager HUD is shared with other games. Identify the grid first.
local drawnCache={}
local balanceCache={}
local balanceByOrdinal={}
local roundFinished=false
local roster={}
local stablePicks={}
local currentOrdinal=0
local afterPicker=false
local function ticketColumns(v)
  local records={}
  for _,x in ipairs({3,10,17,24}) do
    local player=v.text2(x,12,6):match("PL%.(%d+)")
    if player then records[#records+1]={player=tonumber(player),x=x} end
  end
  return records
end

local function cursor(v)
  local col,row=v.workRam(0x1005),v.workRam(0x1008)
  if col==10 and row==7 then return "End" end
  if col<10 and row<8 then return tostring(10*row+col+1) end
end

local function panel(v,first,last)
  local numbers, seen={},{}
  for y=first,last do
    for digits in v.rows[y]:sub(25):gmatch("%d+") do
      local n=tonumber(digits)
      if n>=1 and n<=80 and not seen[n] then numbers[#numbers+1]=n; seen[n]=true end
    end
  end
  table.sort(numbers)
  return numbers
end

local function ticketDetail(v,payout)
  local ledger={}
  for y=23,26 do
    local name=v.text2(3,y,14)
    local wager=v.text2(19,y,10):gsub("%s+","")
    if name~="" then ledger[#ledger+1]={name=name,wager=wager} end
  end
  local records=ticketColumns(v)
  for _,record in ipairs(records) do
    local picks={}
    for y=13,22 do
      local number,hit=nil,false
      -- Five ticket cells followed by the column border. Hits use the red digit tiles.
      for x=record.x,record.x+5 do
        local t=v.tile2(x,y)
        if t<=9 or (t>=0x40 and t<=0x49) then
          number=(number or 0)*10+(t & 0x0f)
          hit=hit or t>=0x40
        elseif number then
          if number>=1 and number<=80 then picks[#picks+1]=number..(hit and " hit" or "") end
          number,hit=nil,false
        end
      end
    end
    record.picks=picks
  end
  local details,balances={},{}
  for i,record in ipairs(records) do
    local account=ledger[i]
    local parts={"Player "..record.player}
    if account then parts[#parts+1]=account.name end
    if #record.picks>0 then parts[#parts+1]="ticket "..table.concat(record.picks,", ") end
    if account and account.wager~="" then
      parts[#parts+1]=(payout and "payout $" or "wager $")..account.wager:gsub("^%$","")
    end
    local shown=balanceCache[record.player]
    if (not shown or not account or shown.name~=account.name) and balanceByOrdinal[i] then
      shown=balanceByOrdinal[i]
    end
    if account and shown and shown.name==account.name then
      balances[#balances+1]=shown.name.." $"..shown.amount
    end
    details[#details+1]=table.concat(parts,", ")
  end
  return table.concat(details,". "),#balances>0 and ("Last shown. "..table.concat(balances,". ")) or nil
end

local function playerResults(v)
  local results,names={},{}
  for y=4,7 do
    local line=v.rows[y+1]
    local caught,total=line:match("(%d+)%s*/%s*(%d+)")
    local name=v.text(10,y,13)
    if caught and name~="" then
      results[#results+1]=name.." caught "..caught.." of "..total
      names[#names+1]=name
    end
  end
  return results,names
end

local function lastShownBalances(names)
  local results={}
  for i,name in ipairs(names) do
    local found
    for _,player in ipairs(roster) do
      if player.name==name then
        if found then found=nil; break end
        found=player.slot
      end
    end
    local shown=balanceByOrdinal[i]
    local bySlot=found and balanceCache[found]
    if bySlot and bySlot.name==name then shown=bySlot end
    if shown and shown.name==name then
      results[#results+1]=shown.name.." $"..shown.amount
    end
  end
  return #results>0 and ("Last shown. "..table.concat(results,". ")) or nil
end

local function gridPicks(v)
  local numbers={}
  for n=1,80 do
    local col=(n-1)%10
    local row=math.floor((n-1)/10)
    local x,y=2+2*col,12+2*row
    local address=0x23c0+math.floor(y/4)*8+math.floor(x/4)
    local shift=math.floor((y%4)/2)*4+math.floor((x%4)/2)*2
    if ((v.ppu(address)>>shift)&3)==0 then numbers[#numbers+1]=n end
  end
  return numbers
end

local function nameFromHud(v)
  return v.text(14,3,16)
end

local function activePickSlot(v)
  local name=nameFromHud(v)
  local matches={}
  for _,player in ipairs(roster) do
    if player.name==name then matches[#matches+1]=player.slot end
  end
  if #matches==1 then return matches[1] end
  if currentOrdinal>=0 and roster[currentOrdinal+1] then return roster[currentOrdinal+1].slot end
  if #matches==0 and currentOrdinal<4 then return currentOrdinal+1 end
end

local function currentGridPicks(v)
  local slot=activePickSlot(v)
  local numbers=gridPicks(v)
  if not slot then return numbers end
  local count=v.workRam(0x101f+slot)
  if count==0 then stablePicks[slot]={}; return {} end
  if #numbers==count then stablePicks[slot]=numbers; return numbers end
  return stablePicks[slot] or {}
end

local function rememberRoster(v)
  if not v.rows[4]:gsub("%s+",""):find("NAMEENTRY",1,true) then return end
  local players={}
  for slot=0,3 do
    local name=v.text(12,9+2*slot,13)
    if name~="" then players[#players+1]={slot=slot+1,name=name} end
  end
  if #players>0 then roster=players end
end

local function uniquePlayerSlot(name)
  local found
  for _,player in ipairs(roster) do
    if player.name==name then
      if found then return nil end
      found=player.slot
    end
  end
  return found
end

function resetKeno()
  drawnCache={}
  balanceCache={}
  balanceByOrdinal={}
  roundFinished=false
  roster={}
  stablePicks={}
  currentOrdinal=0
  afterPicker=false
end

function readKeno(v)
  rememberRoster(v)
  if v.tile(0,0)==0x87 and v.rows[25]:find("APPLICATIONS",1,true) then
    return {id="keno-floor",narrative=true,overview="Three attendants sit below a large Keno board",
      detail=v.text(5,24,22).." "..v.text(5,25,22).." "..v.text(5,26,22)}
  end
  if v.rows[5]:find("THE WINNING NUMBERS",1,true) and v.rows[6]:find("WILL BE ANNOUNCED",1,true) then
    return {id="keno-draw-intro",overview="Keno. The winning numbers will be announced"}
  end
  if v.tile(1,11)~=0xb0 or v.tile(22,11)~=0xb2 or v.tile(1,28)~=0xd0 then
    return nil
  end
  if v.rows[4]:find("CATCH / SELECT",1,true) then
    local caught,total=v.rows[5]:match("(%d+)%s*/%s*(%d+)")
    local focus=caught and ("Caught "..caught.." of "..total)
    -- The lower viewport pans right from the drawn numbers to the payouts.
    if v.scrollX()==256 and v.text2(3,12,4):find("PL",1,true) then
      local payouts={}
      for y=23,26 do
        local name=v.text2(3,y,14)
        local amount=v.text2(19,y,10)
        if name~="" and amount~="" then payouts[#payouts+1]=name..", $"..amount end
      end
      local results,names=playerResults(v)
      local catches=table.concat(results,". ")
      local paid=table.concat(payouts,". ")
      local detail=catches
      if paid~="" then detail=(catches~="" and (catches..". ") or "")..paid end
      local balances=lastShownBalances(names)
      roundFinished=true
      return {id="keno-payout",overview="Keno payouts",detail=detail,balance=balances,narrative=true,
        full="Keno payouts. "..detail..(balances and (". "..balances) or ""),delay=9,
        tableInfo=function()
          local tickets=ticketDetail(v,true)
          return "Keno payouts. "..tickets..(catches~="" and (". "..catches) or "")
        end,
        changes=function(previous)
          if previous and previous.id=="keno-draw" and previous.focus==catches and paid~="" then
            return "Keno payouts. "..paid
          end
        end}
    end
    for _,n in ipairs(panel(v,13,22)) do drawnCache[n]=true end
    local drawn={}
    for n in pairs(drawnCache) do drawn[#drawn+1]=n end
    table.sort(drawn)
    local catches,names=playerResults(v)
    if #catches>0 then focus=table.concat(catches,". ") else catches=nil end
    local detail=#drawn>0 and table.concat(drawn,", ") or nil
    local complete={"Keno draw"}
    if detail then complete[#complete+1]="Drawn numbers "..detail end
    if catches then complete[#complete+1]=table.concat(catches,". ") end
    local tableInfo=table.concat(complete,". ")
    local balances=lastShownBalances(names)
    if balances then complete[#complete+1]=balances end
    return {id="keno-draw",overview="Keno draw",focus=focus,numbers=drawn,narrative=true,
      detail=detail,full=table.concat(complete,". "),tableInfo=tableInfo,catches=catches,balance=balances,delay=3,
      changes=function(previous) if roundFinished and previous and previous.id=="keno-payout" then return "" end end}
  end
  if v.rows[5]:find("MONEY",1,true) and v.rows[6]:find("BET",1,true) then
    drawnCache={}
    if roundFinished then
      balanceCache={}; balanceByOrdinal={}; roundFinished=false; currentOrdinal=-1; afterPicker=false
      stablePicks={}
    end
    local name=nameFromHud(v)
    local balance=v.text(17,4,13):gsub("%s+","")
    local amount=v.text(17,5,13):gsub("%s+","")
    local slot=uniquePlayerSlot(name)
    local shown={name=name,amount=balance}
    if slot then balanceCache[slot]=shown end
    local ordinalIndex=currentOrdinal<0 and 1 or currentOrdinal+1
    balanceByOrdinal[ordinalIndex]=shown
    afterPicker=true
    local overview="Keno wager"..(name~="" and (" for "..name) or "")
    local detail="Bet $"..amount..". Money $"..balance
    return {id="keno-bet",overview=overview,focus=v.moneyColumn(),detail=detail,balance="Balance $"..balance,
      tableInfo=function()
        local picks=panel(v,14,21)
        return overview..". "..detail..(#picks>0 and (". Ticket "..table.concat(picks,", ")) or "")
      end,
      wager={amount=amount,remaining=balance}}
  end
  for _,row in ipairs(v.rows) do
    if row:find("SELECT NUMBERS",1,true) then
      if roundFinished then
        balanceCache={}; balanceByOrdinal={}; roundFinished=false; currentOrdinal=-1; afterPicker=false
        stablePicks={}; drawnCache={}
      end
      if afterPicker then currentOrdinal=currentOrdinal+1; afterPicker=false end
      if currentOrdinal<0 then currentOrdinal=0 end
      local name=nameFromHud(v)
      local help="A marks the number. B removes it. Choose End to set your wager."
      if name=="" then
        drawnCache={}
        return {id="keno-pick",overview="Keno. Select up to 15 numbers",focus=cursor(v),help=help}
      end
      local picks=currentGridPicks(v)
      local overview="Keno. Select up to 15 numbers for "..name
      -- The previous draw can still occupy the panel during the changeover.
      local selected=#picks<=15 and (#picks==0 and "No numbers selected" or
        ("Selected "..table.concat(picks,", "))) or ""
      return {id="keno-pick",overview=overview,focus=cursor(v),detail=selected,picks=picks,help=help}
    end
  end
  local scroll=v.scrollX()
  if scroll>0 and v.text2(3,12,4):find("PL",1,true) then
    local detail,balance
    if scroll==256 then detail,balance=ticketDetail(v) end
    return {id="keno-ticket",overview="Keno tickets",detail=detail,balance=balance,tableInfo=detail,
      full=detail and ("Keno tickets. "..detail..(balance and (". "..balance) or "")) or nil,delay=9}
  end
end
