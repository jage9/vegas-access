local lastBank
local announcedPocket
function resetRoulette()
  lastBank=nil
  announcedPocket=nil
end
local location
-- Red numbered pockets on the cartridge's regular betting layout.
local redNumbers={[1]=true,[3]=true,[5]=true,[7]=true,[9]=true,[12]=true,[14]=true,[16]=true,
  [18]=true,[19]=true,[21]=true,[23]=true,[25]=true,[27]=true,[30]=true,[32]=true,[34]=true,[36]=true}

local function coloredPocket(number)
  if type(number)=="string" then return number..", green" end
  return number..(redNumbers[number] and ", red" or ", black")
end

-- Placed bets are shown as a 2x2 graphic on the roulette table. The visible
-- graphic has no owner or wager amount, so report its bet spot only when the
-- visible tile position matches the mapped main grid.
local function visibleChipInfo(v)
  local function tile(x,y)
    x=x%64
    if x<32 then return v.tile(x,y) end
    return v.tile2(x-32,y)
  end
  local scroll=v.scrollX()%512
  local column=scroll//8
  local markerTops={[224]=true,[226]=true,[228]=true}
  local markerBottoms={[226]=true,[228]=true,[230]=true,[232]=true,
    [242]=true,[244]=true,[246]=true,[248]=true}
  local markers,seen={},{}
  for y=7,26 do
    for screenColumn=-1,32 do
      local x=(column+screenColumn)%64
      local screenX=x*8-scroll
      if screenX < -256 then screenX=screenX+512
      elseif screenX > 256 then screenX=screenX-512 end
      if screenX<256 and screenX+16>0 then
        local leftVisible=screenX<256 and screenX+8>0
        local rightVisible=screenX+8<256 and screenX+16>0
        local top=leftVisible and tile(x,y) or nil
        local bottom=leftVisible and tile(x,y+1) or nil
        if rightVisible then
          local rightTop=tile(x+1,y)-1
          local rightBottom=tile(x+1,y+1)-1
          if top and (top~=rightTop or bottom~=rightBottom) then top=false
          else top,bottom=rightTop,rightBottom end
        end
        local isMarker=top and markerTops[top] and markerBottoms[bottom]
        local key=x..":"..y
        if isMarker and not seen[key] then
          seen[key]=true
          local edge=screenX<0 and "partly visible at the left edge" or
            (screenX+16>256 and "partly visible at the right edge" or "")
          local row=(y-7)//2
          local columnIndex=(x-5)//2
          local spot
          if y<=17 and y%2==1 and x>=7 and x<=51 and x%2==1 then
            spot=location(columnIndex,row,0)
          end
          if spot then
            markers[#markers+1]=(edge~="" and (edge..", ") or "")..spot
          else
            local screenColumn=math.max(0,screenX)//8+1
            markers[#markers+1]=(edge~="" and edge..", " or "")..
              "visible chip marker at screen row "..(y+1)..", column "..screenColumn
          end
        end
      end
    end
  end
  if #markers==0 then return "No chips in view." end
  return "Chips. "..table.concat(markers,". ")
end

local function makeTableInfo(v,name,place,money)
  return function()
    return "Roulette. "..name..(place and (". "..place) or "")..". "..money..". "..visibleChipInfo(v)
  end
end

-- Both roulette games draw the same 38 pockets in this physical order.
-- The index is set while the strip still moves. Read it only when the
-- caller sees the settled phase AND the ball is beside the final pocket.
local pockets={28,"zero",2,14,35,23,4,16,33,21,6,18,31,19,8,12,29,25,10,27,
  "double zero",1,13,36,24,3,15,34,22,5,17,32,20,7,11,30,26,9}

function settledRoulettePocket(v)
  for _,s in ipairs(v.sprites) do
    if s.tile==0x24 and s.x==194 and s.y==128 then
      local pocket=pockets[v.ram(0x6ef)//2+1]
      if pocket then return coloredPocket(pocket),type(pocket)=="string" end
    end
  end
end

local function reportPocket(pocket)
  if not pocket or pocket==announcedPocket then return "" end
  announcedPocket=pocket
  return pocket,true
end

location=function(x,y,id)
  local outside={"Third dozen","Second dozen","First dozen","19 to 36","Odd","Black","Red","Even","1 to 18"}
  if id>=145 and id<=153 then return outside[id-144] end
  if x==0 then return "Two to one, column ending in "..tostring(36-y//2) end
  if x==24 then
    return ({[1]="Double zero",[3]="Zero and double zero",[4]="Zero"})[y]
  end
  if x<1 or x>23 or y<0 or y>5 then return nil end
  local top=36-3*((x-1)//2)
  local nums={}
  for n=top,top-(x%2==0 and 3 or 0),-3 do
    if y==0 then
      for v=n,n-2,-1 do nums[#nums+1]=v end
    else
      nums[#nums+1]=n-(y-1)//2
      if y%2==0 then nums[#nums+1]=n-y//2 end
    end
  end
  table.sort(nums)
  -- The numbered cells carry no printed "Bet on" prefix.  Keep the
  -- selection itself available to speech, but do not invent a label that is
  -- absent from the visible table.
  return table.concat(nums,", ")
end

function readRoulette(v)
  local wagerHud=v.rows[5]:find("MONEY",1,true) and v.rows[6]:find("BET",1,true) and v.tile(0,7)==0
  if wagerHud then
    announcedPocket=nil
    local place=location(v.ram(0x6e5),v.ram(0x6e8),v.ram(0x6eb))
    local name=v.text(3,3,26)
    local remaining,amount=v.text(13,4,12),v.text(13,5,12)
    local money="Money $"..remaining..". Bet $"..amount
    local balance=remaining:match("^%d+%.%d%d$") and ("Balance $"..remaining) or nil
    if balance and name~="" then lastBank="Last shown for "..name..": $"..remaining end
    -- Cartridge work RAM holds the editor state through the blinking cursor;
    -- values 4 and 5 are both active editing (5 includes cursor-on frames).
    local editor=v.workRam(0x1000)
    if editor==4 or editor==5 then
      local info=makeTableInfo(v,name,place,money)
      local column=v.moneyColumn()
      -- Match blackjack's betting HUD: a zero bet is visible to T, but the
      -- automatic opening line only needs the available cash.
      local visibleMoney=amount=="0.00" and ("Money $"..remaining) or money
      local wagerText="Set wager. "..visibleMoney..(column and (". "..column) or "")
      return {id="roulette-amount",overview="Set wager",focus=column,detail=visibleMoney,balance=balance,
        intro=wagerText,full=wagerText,
        wager=balance and amount:match("^%d+%.%d%d$") and {amount=amount,remaining=remaining} or nil,
        tableInfo=info}
    end
    local info=makeTableInfo(v,name,place,money)
    return {id="roulette",overview="Roulette. "..name,
      fromWager=place and (place..". $"..amount),
      focus=place,detail=money,balance=balance,
      help="Use the arrows to choose a spot. Press A to bet or B to finish.",
      tableInfo=info}
  end
  -- The result board has a stable lower-left decoration; bet chips may replace
  -- tiles elsewhere on the board, including beneath the winning marker.
  if v.tile(0,4)==0 and v.tile(0,7)==0 and v.tile(6,8)==1 and v.tile(2,11)==0x23 then
    local winner
    for _,s in ipairs(v.sprites) do
      if s.tile==0x1a then
        -- The winning hand moves with the table. In multiplayer the wager
        -- cursor can still point at a player's chip while this hand marks the win.
        local x=(s.x+v.scrollX())%512
        local y=s.y-1
        if x==440 and (y==80 or y==128) then
          winner=coloredPocket(y==80 and "double zero" or "zero")
        elseif x>=56 and x<=408 and (x-56)%32==0 and y>=72 and y<=136 and (y-72)%32==0 then
          winner=coloredPocket(36-3*((x-56)//32)-(y-72)//32)
        end
      end
    end
    local info=function()
      local pocket=winner or announcedPocket
      return "Roulette result"..(pocket and (". "..pocket) or "")..". "..visibleChipInfo(v)
    end
    return {id="roulette-result",overview="Roulette result",focus=winner,balance=lastBank,
      changes=function() return reportPocket(winner) end,tableInfo=info,delay=0}
  end
  if v.tile(2,11)==0x30 and v.tile(17,14)==0x30 and v.tile(29,14)==0x30 and v.tile(27,12)==0x2c then
    local amounts,balances,announcements,accounts={},{},{},{}
    for y=13,22,3 do
      local name=v.text(3,y,14)
      local payout,cash=v.text(18,y-1,11),v.text(18,y,11)
      if name~="" and payout~="" and cash~="" then
        local award=name..", payout $"..payout
        local detail=award..", money $"..cash
        amounts[#amounts+1]=detail
        balances[#balances+1]=name..", balance $"..cash
        local announcement=payout=="0.00" and detail or award
        announcements[#announcements+1]=announcement
        accounts[y]={name=name,payout=payout,cash=cash,announcement=announcement}
      end
    end
    local balance=#balances>0 and table.concat(balances,". ") or nil
    if balance then lastBank="Last shown. "..balance end
    local tableInfo="Payouts. "..table.concat(amounts,". ")
    return {id="roulette-payout",overview="Payouts",detail=table.concat(amounts,". "),balance=balance,
      intro=#announcements>0 and ("Payouts. "..table.concat(announcements,". ")) or "Payouts",
      tableInfo=tableInfo,
      accounts=accounts,textDelay=12,narrative=true,
      changes=function(previous)
        if not previous or previous.id~="roulette-payout" then return end
        local changes={}
        for y=13,22,3 do
          local now,before=accounts[y],previous.accounts[y]
          if now and (not before or before.name~=now.name) then
            changes[#changes+1]=now.announcement
          elseif now and now.payout=="0.00" and (now.cash~=before.cash or now.payout~=before.payout) then
            -- The cartridge counts the award down to zero as it credits the bankroll.
            changes[#changes+1]=now.name..", balance $"..now.cash
          end
        end
        return table.concat(changes,". ")
      end}
  end
  -- The portrait depends on who is playing. The table rail and the wheel's
  -- framed inset are the same with a different portrait in the upper left.
  if v.tile(12,11)==0x56 and v.tile(0,16)==0x43 and v.tile(0,19)==0x41
      and v.tile(1,25)==0x46 and v.tile(0,29)==0x48 then
    if v.tile(18,10)==0x30 and v.tile(29,21)==0x30 then
      if v.workRam(0x1000)==9 then
        local pocket=settledRoulettePocket(v)
        if pocket then
          return {id="roulette-wheel",overview="Roulette wheel",focus=pocket,balance=lastBank,
            tableInfo="Roulette wheel. "..pocket,delay=0,changes=function() return reportPocket(pocket) end}
        end
      end
      return {id="roulette-wheel",overview="Roulette wheel",tableInfo="Roulette wheel",balance=lastBank,narrative=true}
    end
    return {id="roulette-table",overview="Roulette table",intro="",tableInfo="Roulette table",balance=lastBank,narrative=true}
  end
end
