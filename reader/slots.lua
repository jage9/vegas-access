-- Slot machine selection and visible reels, Vegas Dream (USA).
local stakes={1,5,25,50,100}
local floorConfirmHeld=false
local floorSeen=false
local rejectedFloorAttempt

local function floorFocus(v)
  -- This menu's selection index advances before the blinking arrow becomes
  -- visible again; the OAM cursor can therefore lag one full blink cycle.
  -- Captured frames show $C2 values 0..5 for these six ordered choices.
  local selected=v.ram(0xc2)
  if selected==5 then return "Jackpot Bar" end
  local stake=stakes[selected+1]
  if stake then return "Pot-O-Gold, $"..stake end
end

local function allVisibleBanksBelow(bankText, stake)
  if type(bankText)~="string" then return false end
  local count=0
  for amount in bankText:gmatch("%$(%d+%.%d%d)") do
    count=count+1
    if tonumber(amount)>=stake then return false end
  end
  return count>0
end

-- The denomination is painted beside the reels. Decode the meter on the
-- current screen, including when the player has just loaded a save state.
local meter={
  [0x01a1]=1, [0x01e4]=5, [0xa2e4]=25, [0xe4a0]=50, [0xa1e5]=100,
}
local symbols={
  [0x01]="blank", [0x05]="seven", [0x0a]="watermelon", [0x11]="cherries", [0x17]="blue fruit",
  [0x1b]="lemon", [0x1f]="bell", [0x25]="bar", [0x51]="jackpot bar",
  [0x59]="triple bar", [0x61]="double bar",
}
local lastBalance,lastSlotPlayer
local seatOwners,seatBalances,lastBankBySeat,preWagerBySeat={},{},{},{}
local jackpotActive=false
local activeSpinning=false
local spinStartBalance, spinLines, spinStartSeat, spinStartPlayer
local payoutPending, stableBalance, stableFrames= false, nil, 0
local pendingTurn
local latchedResultFlags
local suppressPostResult=false
local lastSettledSeat,lastSettledPlayer
local shownJackpotBetBySeat,shownJackpotRemainingBySeat={},{}
local jackpotWinSpoken=false
local lastChance=false
local lastChanceSpinning=false
local lastChanceResult=false
local lastChanceDialogue
local lastChanceHistory
local lastChancePaid=false
local heldIncreaseKeys={a=false,up=false}
local refusalReported=false
local activeSlotKind
local lastPotLineCountBySeat,lastPotBankBySeat={},{}

local function increasePressed(v)
  local pad=v.pad
  local pressed=(pad.a and not heldIncreaseKeys.a) or (pad.up and not heldIncreaseKeys.up)
  heldIncreaseKeys.a=pad.a
  heldIncreaseKeys.up=pad.up
  if not pad.a and not pad.up then refusalReported=false end
  return pressed
end

local function joinedDialogue(lines)
  local text=table.concat(lines or {}," ")
  return text:gsub("%s+"," "):gsub("^%s+",""):gsub("%s+$","")
end

local function newDialogueText(current, history)
  if not history or history=="" then return current end
  for i=#current,1,-1 do
    local ch=current:sub(i,i)
    if (ch:match("%s") or ch:match("%p")) and history:find(current:sub(1,i),1,true) then
      return current:sub(i+1):gsub("^%s+","")
    end
  end
  if history:find(current,1,true) then return "" end
  return current
end

local currentPlayer
local function registeredSeat(v, seat)
  if seat==nil or seat<0 or seat>3 or not v.workRam then return false end
  return (v.workRam(0x1c00+seat*0x20)&0x80)~=0
end

local function balance(v)
  local seat=v.ram(0x55)
  if not registeredSeat(v,seat) then seat=nil end
  local player=currentPlayer(v)
  local fresh=false
  if v.rows[6] and v.rows[6]:find("MONEY",1,true) then
    local amount=v.text(17,5,13)
    if amount~="" then
      lastBalance="Balance $"..amount
      fresh=true
      if seat~=nil then
        seatBalances[seat]=lastBalance
        if player then seatOwners[seat]=player end
      end
    end
  end
  local current=(seat~=nil and seatBalances[seat]) or (seat==nil and lastBalance)
  return current,seat,player,fresh
end

local function bankNumber(text)
  local value=text and text:match("Balance %$(%d+%.%d%d)")
  return value and math.floor(tonumber(value)*100+0.5)
end

local function resultHint(v)
  local message=v.text(10,7,20)
  if message=="" or not v.rows[6]:find("MONEY",1,true) then return nil end
  message=message:gsub("%s+([!?.])","%1"):lower()
  return message:sub(1,1):upper()..message:sub(2)
end

local function fullText(overview, focus, detail, money)
  local parts={overview,focus,detail,money}
  local out={}
  for _,part in ipairs(parts) do
    if part and part~="" then out[#out+1]=part end
  end
  return table.concat(out,". ")
end

local function withBalance(text, money)
  if money and money~="" then return text..". "..money end
  return text
end

currentPlayer=function(v)
  local name=v.text(11,3,13)
  local seat=v.ram(0x55)
  if not registeredSeat(v,seat) then return nil end
  if name:match("^Mr%.") or name:match("^Ms%.") then
    lastSlotPlayer=name
    if seat~=nil then seatOwners[seat]=name end
  end
  return seatOwners[seat]
end

local function withPlayer(v, text)
  -- The previous name stays on the board while the game skips empty seats.
  local player=currentPlayer(v) or lastSlotPlayer
  return player and (player..". "..text) or text
end

local function playerChangeCue(scene,last)
  if not last or last.id~=scene.id or scene.seat==nil or last.seat==nil or scene.seat==last.seat then return nil end
  if scene.player==last.player then return (scene.focus or "Player changed")..". Player "..(scene.seat+1) end
  return scene.focus
end

local function isPassPrompt(v)
  local row=v.rows[6]
  return row~=nil and row:find("PASS GAME?",1,true)~=nil
end
local function reels(v)
  local lines={}
  for _,line in ipairs({{17,"Center"},{13,"Top"},{21,"Bottom"}}) do
    local result={}
    for x=9,21,6 do
      local t=v.tile(x,line[1])
      -- Stationary symbols use the background. Spinning reels use sprites
      -- over cleared cells; wait until all three have stopped.
      if t==0 or not symbols[t] then return "Reels spinning" end
      result[#result+1]=symbols[t]
    end
    lines[#lines+1]=line[2]..", "..table.concat(result,", ")
  end
  return table.concat(lines,". ")
end

-- A cleared reel is an implementation detail of the animation, not text on
-- the machine.  Keep the marker internally for spin-state detection, but do
-- not announce it as if it were printed on the screen.
local function spokenReels(detail)
  if detail=="Reels spinning" then return nil end
  return detail
end

local function seatLedger(v, seat)
  if seat==nil or seat<0 or seat>3 or not v.workRam then return nil end
  local base=0x1c14+seat*0x20
  local function bcd(value)
    if not value then return nil end
    local tens=(value>>4)&0x0f
    local units=value&0x0f
    if tens>9 or units>9 then return nil end
    return tens*10+units
  end
  local dollars=0
  for address=base-4,base+1 do
    local group=bcd(v.workRam(address))
    if group==nil then return nil end
    dollars=dollars*100+group
  end
  local cents=bcd(v.workRam(base+2))
  if cents==nil then return nil end
  return dollars*100+cents
end

local function latchSettledFlags(v, detail)
  if detail=="Reels spinning" or latchedResultFlags then return end
  -- Phase 7 evaluates the stopped reels. Earlier phases still hold the last spin's flags.
  if v.ram(0xa8)~=7 or v.workRam(0x1000)==0 then return end
  local flags={}
  for i=0,2 do
    flags[i+1]=v.workRam(0x1033+i)
  end
  latchedResultFlags=flags
end

local function noWinningLine(flags)
  if not flags then return false end
  for _,flag in ipairs(flags) do if flag~=0xff then return false end end
  return true
end

local function clearRoundAccounting()
  seatOwners={}
  seatBalances={}
  lastBankBySeat={}
  preWagerBySeat={}
  shownJackpotBetBySeat={}
  shownJackpotRemainingBySeat={}
  lastPotLineCountBySeat={}
  lastPotBankBySeat={}
  lastBalance=nil
  activeSpinning=false
  payoutPending=false
  pendingTurn=nil
  spinStartBalance=nil
  spinStartSeat=nil
  spinStartPlayer=nil
  spinLines=nil
  latchedResultFlags=nil
  stableBalance=nil
  stableFrames=0
  jackpotWinSpoken=false
  suppressPostResult=false
  lastSettledSeat=nil
  lastSettledPlayer=nil
end

local finalPayoutText
local function finishPendingPayout(cash, activeSeat, activePlayer, activeFocus)
  if cash==nil then return nil end
  if not noWinningLine(latchedResultFlags) and cash<=(spinStartBalance or cash) then
    stableBalance=cash
    stableFrames=0
    return nil
  end
  if stableBalance==cash then stableFrames=stableFrames+1 else stableBalance=cash; stableFrames=0 end
  if stableFrames<12 then return nil end
  payoutPending=false
  suppressPostResult=true
  lastSettledSeat=spinStartSeat
  lastSettledPlayer=spinStartPlayer
  local speech=finalPayoutText(cash)
  if activeSeat~=nil and spinStartSeat~=nil and activeSeat~=spinStartSeat and activePlayer and activeFocus then
    pendingTurn={seat=activeSeat,player=activePlayer,focus=activeFocus,duplicate=activePlayer==spinStartPlayer}
  end
  spinStartBalance=nil; spinStartSeat=nil; spinStartPlayer=nil; spinLines=nil
  stableBalance=nil
  stableFrames=0
  latchedResultFlags=nil
  return speech
end

local function beginSpin(seat, player, bank, lines)
  activeSpinning=true
  payoutPending=false
  pendingTurn=nil
  suppressPostResult=false
  spinStartSeat=seat
  spinStartPlayer=player
  spinStartBalance=bank
  if seat~=nil then preWagerBySeat[seat]=nil end
  spinLines=lines
  stableBalance=nil
  stableFrames=0
  latchedResultFlags=nil
end

local function postSettlementTurn(scene)
  if not suppressPostResult then return nil end
  if scene.seat~=nil and scene.seat~=lastSettledSeat and scene.player and scene.focus then
    suppressPostResult=false
    local duplicate=scene.player==lastSettledPlayer
    lastSettledSeat,lastSettledPlayer=scene.seat,scene.player
    return duplicate and ("Player "..(scene.seat+1)..". "..scene.focus) or scene.focus
  end
  return ""
end

finalPayoutText=function(cash)
  if cash==nil or spinStartBalance==nil then return cash and string.format("Balance $%.2f",cash/100) or nil end
  local returned=cash-spinStartBalance
  if returned>0 then
    return string.format("Payout $%.2f. Balance $%.2f",returned/100,cash/100)
  end
  return string.format("No payout. Balance $%.2f",cash/100)
end

function readSlots(v)
  if v.tile(0,0)==0xc9 and v.tile(9,0)==0x4b and v.tile(25,0)==0x2b and v.tile(0,20)==0x0d then
    if not floorSeen then clearRoundAccounting() end
    jackpotActive=false
    activeSlotKind=nil
    lastPotLineCountBySeat,lastPotBankBySeat={},{}
    lastSlotPlayer=nil
    local selected=floorFocus(v) or "unknown machine"
    local aDown=v.pad.a
    local newPress=floorSeen and aDown and not floorConfirmHeld
    floorSeen=true
    floorConfirmHeld=aDown
    local stake=tonumber(selected:match("%$(%d+)"))
    if newPress and stake and selected:find("^Pot%-O%-Gold") then
      rejectedFloorAttempt={frame=v.frame or 0,stake=stake,
        insufficient=allVisibleBanksBelow(v.lastBalance,stake)}
    end
    local rejection
    if rejectedFloorAttempt then
      if rejectedFloorAttempt.stake~=stake then
        rejectedFloorAttempt=nil
      elseif (v.frame or 0)-rejectedFloorAttempt.frame>=24 then
        local insufficient=rejectedFloorAttempt.insufficient
        rejectedFloorAttempt=nil
        if insufficient then
          rejection="Not enough money for the $"..stake.." "..selected:match("^(.-),").." machine"
        else
          rejection="The $"..stake.." machine did not open"
        end
      end
    end
    local scene={id="slots-lobby",overview="Slot machine floor",focus=floorFocus(v),
      intro="Slot machine floor. Selected "..selected,
      full="Slot machine floor. Selected "..selected..". Pot-O-Gold bets $1, $5, $25, $50, or $100. Jackpot Bar.",
      help="Use Up or Down to choose a machine, then press A to enter."}
    if rejection then scene.changes=function() return rejection end end
    return scene
  end
  floorSeen=false
  rejectedFloorAttempt=nil
  floorConfirmHeld=false
  -- The third column is cleared by the game while the reels are moving.
  if v.tile(0,12)~=0x90 or v.tile(7,12)~=0x83 or v.tile(0,28)~=0xab then
    activeSlotKind=nil
    lastPotLineCountBySeat,lastPotBankBySeat={},{}
    return nil
  end
  if not activeSpinning and v.tile(17,13)==0x96 and v.tile(26,13)==0x96 and v.tile(26,22)==0x96 then
    return {id="slots-handle",overview="Slot machine lever",intro="Slot machine lever close-up",
      full="Slot machine lever close-up"}
  end
  local jackpot=v.tile(27,17)==0x76 and v.tile(28,17)==0x77
  local amount=meter[v.tile(28,17)*256+v.tile(29,17)]
  if not jackpot and not amount then activeSlotKind=nil; lastPotLineCountBySeat,lastPotBankBySeat={},{}; return nil end
  local increaseKeyPressed=increasePressed(v)
  local machineKind=jackpot and "jackpot" or "pot"
  local established=activeSlotKind==machineKind
  if not established then lastPotLineCountBySeat,lastPotBankBySeat={},{} end
  activeSlotKind=machineKind
  local currentBalance,seat,player,bankFresh=balance(v)
  local bank=bankNumber(currentBalance)
  if bankFresh and bank and seat~=nil then
    local previous=lastBankBySeat[seat]
    if previous and bank<previous and not activeSpinning and not payoutPending and not preWagerBySeat[seat] then
      preWagerBySeat[seat]=previous
    end
    lastBankBySeat[seat]=bank
  end
  local settlementCash=spinStartSeat~=nil and seatLedger(v,spinStartSeat) or nil
  if settlementCash==nil and seat==spinStartSeat and bankFresh then settlementCash=bank end
  if jackpot then
    if isPassPrompt(v) then
      jackpotActive=true
      local prompt=withPlayer(v,"Jackpot Bar. Pass game? A: yes. B: no")
      return {id="slots-pass",overview=prompt,intro=prompt,full=prompt,balance=balance(v)}
    end
    jackpotActive=true
  end
  if jackpotActive then
    local overview="Jackpot Bar"
    local hint=resultHint(v)
    local detail=reels(v)
    if activeSpinning then latchSettledFlags(v,detail) end
    local focus=withPlayer(v,"Hit line")
    local wagerSeat=seat
    local shownJackpotBet=wagerSeat and shownJackpotBetBySeat[wagerSeat]
    local shownJackpotRemaining=wagerSeat and shownJackpotRemainingBySeat[wagerSeat]
    local previousJackpotBet,previousJackpotRemaining=shownJackpotBet,shownJackpotRemaining
    if not amount then
      shownJackpotBet,shownJackpotRemaining=nil,nil
      if wagerSeat then shownJackpotBetBySeat[wagerSeat],shownJackpotRemainingBySeat[wagerSeat]=nil,nil end
    elseif amount~=shownJackpotBet and bank then
      -- The game paints the new cash a frame before the new bet symbol.
      -- Report the pair once both fields belong to this selection.
      shownJackpotBet=amount
      shownJackpotRemaining=currentBalance:match("Balance %$(%d+%.%d%d)")
      if wagerSeat then
        shownJackpotBetBySeat[wagerSeat]=shownJackpotBet
        shownJackpotRemainingBySeat[wagerSeat]=shownJackpotRemaining
      end
    end
    local displayedWager=shownJackpotBet and shownJackpotRemaining and
      {amount=string.format("%d.00",shownJackpotBet),remaining=shownJackpotRemaining} or nil
    local wager=seat and bank and displayedWager and preWagerBySeat[seat] and
      preWagerBySeat[seat]-bank==shownJackpotBet*100 and displayedWager or nil
    local refusal
    local acceptedIncrease=(previousJackpotBet and shownJackpotBet and shownJackpotBet>previousJackpotBet) or
      (previousJackpotRemaining and shownJackpotRemaining and
        tonumber(shownJackpotRemaining)<tonumber(previousJackpotRemaining))
    if established and increaseKeyPressed and not acceptedIncrease and not refusalReported and not activeSpinning and not payoutPending and
       detail~="Reels spinning" and wager then
      local nextBet=({[1]=5,[5]=25,[25]=50,[50]=100})[shownJackpotBet]
      local remaining=tonumber(wager.remaining)
      if nextBet and remaining and remaining<(nextBet-shownJackpotBet) then
        refusal="Not enough money to increase the Jackpot Bar bet to $"..nextBet
        refusalReported=true
      end
    end
    local instructions=withPlayer(v,"Jackpot Bar")
    local fullInstructions=instructions
    if displayedWager then fullInstructions=fullInstructions..". Selected bet $"..displayedWager.amount..", $"..displayedWager.remaining.." remaining" end
    local spokenDetail=spokenReels(detail)
    local tableInfo=fullText(fullInstructions,focus,spokenDetail,currentBalance)
    local s={id="slots-jackpot",overview=overview,focus=focus,detail=spokenDetail,balance=currentBalance,player=player,seat=seat,
      slotWager=wager,intro=withBalance(instructions,currentBalance),full=tableInfo,tableInfo=tableInfo,
      help=withPlayer(v,"Up or A increases the bet. Down decreases it. B spins. The center line pays."),
      textDelay=12,delay=refusal and 0 or nil}
    s.changes=function(last)
      if pendingTurn and not payoutPending then
        local turn=pendingTurn; pendingTurn=nil
        lastSettledSeat,lastSettledPlayer=turn.seat,turn.player
        suppressPostResult=false
        if turn.duplicate then return "Player "..(turn.seat+1)..". "..turn.focus end
        return turn.focus
      end
      if refusal then return refusal end
      if not activeSpinning and not payoutPending and wager and last and last.id==s.id and
         (not last.slotWager or last.slotWager.amount~=wager.amount or last.slotWager.remaining~=wager.remaining) then
        return "$"..wager.amount:gsub("%.00$","")..", $"..wager.remaining:gsub("%.00$","").." remaining",true
      end
      if detail=="Reels spinning" then
        if not activeSpinning then
          if seat==nil or bank==nil then return "" end
          beginSpin(seat,player,bank,1)
          jackpotWinSpoken=false
          return ""
        end
        return ""
      elseif activeSpinning then
        if not latchedResultFlags then return "" end
        activeSpinning=false
        payoutPending=true
        stableBalance=nil
        stableFrames=0
        local line=detail:match("(Center, [^.]+)") or detail
        if hint then jackpotWinSpoken=true end
        return line..(hint and (". "..hint) or "")
      elseif payoutPending and hint and not jackpotWinSpoken then
        jackpotWinSpoken=true
        return hint
      elseif payoutPending then
        local cash=settlementCash
        if cash==nil and noWinningLine(latchedResultFlags) then cash=bankNumber(seatBalances[spinStartSeat]) end
        return finishPendingPayout(cash,seat,player,focus) or ""
      end
      local handoff=postSettlementTurn(s)
      if handoff~=nil then return handoff end
      if activeSpinning or payoutPending then return nil end
      local change=playerChangeCue(s,last)
      if change then return change end
    end
    return s
  end
  local count=0
  for _,a in ipairs({0x23e0,0x23d8,0x23e8}) do
    if v.ppu(a)==0x66 then count=count+1 end
  end
  local overview="Pot-O-Gold, $"..amount
  local potSeat=seat
  local previousLineCount=potSeat and lastPotLineCountBySeat[potSeat]
  local previousPotBank=potSeat and lastPotBankBySeat[potSeat]
  local acceptedIncrease=(previousLineCount and count>previousLineCount) or
    (previousPotBank and bank and bank<previousPotBank)
  if potSeat then lastPotLineCountBySeat[potSeat],lastPotBankBySeat[potSeat]=count,bank end
  if isPassPrompt(v) then
    local prompt=withPlayer(v,overview..". Pass game? A: yes. B: no")
    return {id="slots-pass",overview=prompt,intro=prompt,full=prompt,balance=currentBalance}
  end
  local hint=resultHint(v)
  local focus=withPlayer(v,hint or "Paylines selected, "..count)
  local detail=reels(v)
  if activeSpinning then latchSettledFlags(v,detail) end
  local instructions=withPlayer(v,overview.." machine")
  local activeRows={"Center","Top","Bottom"}
  local selected={}
  for i,a in ipairs({0x23e0,0x23d8,0x23e8}) do
    if v.ppu(a)==0x66 then selected[#selected+1]=activeRows[i] end
  end
  local spokenDetail=spokenReels(detail)
  if spokenDetail and #selected>0 then
    local pieces={}
    for _,row in ipairs(selected) do
      local match=detail:match(row..", ([^.]+)")
      if match then pieces[#pieces+1]=row..", "..match end
    end
    spokenDetail=table.concat(pieces,". ")
  end
  local s={id="slots-pot",overview=overview,focus=focus,detail=spokenDetail,balance=currentBalance,
    hint=hint,player=player,seat=seat,count=count,
    help=withPlayer(v,"Press A to place a line at $"..amount..". Up adds a line, Down removes one, and B spins."),
    intro=withBalance(instructions,currentBalance),full=fullText(instructions,focus,spokenDetail,currentBalance),textDelay=12}
  local lineText="Lines: 2 top, 1 center, 3 bottom. "..
    (#selected>0 and ("Selected lines "..table.concat(selected,", ")) or "No lines selected")
  -- T is the explicit table query, so retain all three visible rows there;
  -- automatic focus speech remains limited to the selected lines.
  s.tableInfo=fullText(instructions,lineText,spokenReels(detail),currentBalance)..string.format(". Total wager $%d.00",count*amount)
  local refusal
  if established and increaseKeyPressed and not acceptedIncrease and not refusalReported and not activeSpinning and not payoutPending and
     detail~="Reels spinning" and count<3 and bank and bank<amount*100 then
    refusal=count>0 and "Not enough money for another $"..amount.." line" or
      "Not enough money for a $"..amount.." line"
    refusalReported=true
    s.delay=0
  end
  s.changes=function(last)
    if pendingTurn and not payoutPending then
      local turn=pendingTurn; pendingTurn=nil
      lastSettledSeat,lastSettledPlayer=turn.seat,turn.player
      suppressPostResult=false
      if turn.duplicate then return "Player "..(turn.seat+1)..". "..turn.focus end
      return turn.focus
    end
    if refusal then return refusal end
    if last and last.id==s.id and last.player==s.player and last.count~=count and
       not activeSpinning and not payoutPending and bank and preWagerBySeat[seat] and
       preWagerBySeat[seat]-bank==count*amount*100 then
      local cash=currentBalance:match("Balance %$(%d+%.%d%d)"):gsub("%.00$","")
      return "$"..(count*amount)..", $"..cash.." remaining",true
    end
    if detail=="Reels spinning" then
      if not activeSpinning then
        if seat==nil or bank==nil then return "" end
        beginSpin(seat,player,bank,count)
        return ""
      end
      return ""
    elseif activeSpinning then
      if not latchedResultFlags then return "" end
      activeSpinning=false
      payoutPending=true
      stableBalance=nil
      stableFrames=0
      local resultRows={}
      for i,row in ipairs(activeRows) do
        if i<=(spinLines or 0) then
          local match=detail:match(row..", ([^.]+)")
          if match then resultRows[#resultRows+1]=row..", "..match end
        end
      end
      return table.concat(resultRows,". ")..(hint and (". "..hint) or "")
    elseif hint and last and last.hint~=hint then
      return hint
    elseif payoutPending then
      local cash=settlementCash
      if cash==nil and noWinningLine(latchedResultFlags) then cash=bankNumber(seatBalances[spinStartSeat]) end
      return finishPendingPayout(cash,seat,player,focus) or ""
    end
    local handoff=postSettlementTurn(s)
    if handoff~=nil then return handoff end
    if activeSpinning or payoutPending then return nil end
    local change=playerChangeCue(s,last)
    if change or (last and last.id==s.id and last.hint and not hint) then
      return change or focus
    end
  end
  return s
end

local function payoutCoinVisible(v)
  for _,sprite in ipairs(v.sprites) do
    if sprite.attr==0x02 and sprite.x>=64 and sprite.x<160 and
       sprite.y>=200 and sprite.tile>=0x8c and sprite.tile<=0xb2 then return true end
  end
  return false
end

-- Vegas Dream story mode overlays its final slot pull on scrolling dialogue.
-- Keep the dialogue scene and add only the live spin/result cues to it.
function readLastChance(v, scene)
  -- Main scene 08 owns the story machine. The ordinary Jackpot Bar also
  -- covers its balance when offering to pass, using the same reel artwork.
  if v.ram(0x4f)~=8 then
    lastChancePaid=false
    if lastChance then
      lastChance=false
      lastChanceSpinning=false
      lastChanceResult=false
      lastChanceDialogue=nil
      lastChanceHistory=nil
    end
    return nil
  end
  local board=v.tile(0,12)==0x90 and v.tile(7,12)==0x83 and v.tile(0,28)==0xab
  local jackpot=board and v.tile(27,17)==0x76 and v.tile(28,17)==0x77
  local hasMoney=jackpot and v.text(11,5,6)=="MONEY$"
  local initialJackpots=v.tile(9,16)==0x4f and v.tile(15,16)==0x4f and v.tile(21,16)==0x4f
  local isDialogue=scene and scene.id=="dialogue"
  if scene and not isDialogue then
    lastChance=false
    lastChanceSpinning=false
    lastChanceResult=false
    lastChanceDialogue=nil
    lastChanceHistory=nil
    return nil
  end
  if isDialogue then
    local text=(scene.detail or ""):upper()
    if board and jackpot and not hasMoney and text:find("LAST CHANCE",1,true) and text:find("PULL THE LEVER",1,true) then
      lastChance=true
    end
    if lastChance then lastChanceDialogue=scene end
  elseif not board then
    lastChance=false
    lastChanceSpinning=false
    lastChanceResult=false
    lastChanceDialogue=nil
    lastChanceHistory=nil
    return nil
  end
  -- Before the final pull, the story shows three static JP BAR pictures while
  -- the character explains the offer. A real or loaded spin has changed reels.
  if jackpot and not hasMoney and not initialJackpots then lastChance=true end
  -- The three starting jackpot pictures also appear during the earlier
  -- bankruptcy dialogue. Use the unique story text to enter this mode; then
  -- require the no-money Jackpot board before reading its reels.
  if not lastChance then return nil end
  if isDialogue then lastChanceDialogue=scene end
  if not isDialogue and not board then return nil end
  local s=scene or {
    id="dialogue",overview="Dialogue",
    detail=lastChanceDialogue and lastChanceDialogue.detail or "",
    lines=lastChanceDialogue and lastChanceDialogue.lines or {},
    delay=24,
  }
  if s.id~="dialogue" then return nil end
  s.changes=function(last)
    local additions={}
    local currentText=joinedDialogue(s.lines)
    if not lastChanceHistory and last and last.id=="dialogue" then
      lastChanceHistory=joinedDialogue(last.lines)
    end
    local newText=newDialogueText(currentText,lastChanceHistory)
    if newText~="" then
      additions[#additions+1]=newText
      if lastChanceHistory and lastChanceHistory~="" then lastChanceHistory=lastChanceHistory.." "..currentText
      else lastChanceHistory=currentText end
    end
    -- Stage 3 leaves three stationary JP BAR pictures on screen while the
    -- operator waits for A. Only stage 4 animates the actual pull.
    if jackpot and not hasMoney and v.ram(0x50)==4 and not initialJackpots then
      local result=reels(v)
      if result=="Reels spinning" then
        if not lastChanceSpinning then
          lastChanceSpinning=true
          lastChanceResult=false
          -- The cleared reel cells are not a printed status message.
        end
      elseif lastChanceSpinning and not lastChanceResult then
        lastChanceSpinning=false
        lastChanceResult=true
        additions[#additions+1]=result:match("(Center, [^.]+)") or result
      end
    end
    if jackpot and not hasMoney and not lastChancePaid and payoutCoinVisible(v) then
      lastChancePaid=true
      additions[#additions+1]="Coins spill into the payout tray"
    end
    if #additions>0 then return table.concat(additions," ") end
  end
  return s
end

function resetSlots()
  floorSeen=false
  floorConfirmHeld=false
  rejectedFloorAttempt=nil
  heldIncreaseKeys={a=false,up=false}
  refusalReported=false
  activeSlotKind=nil
  clearRoundAccounting()
  lastSlotPlayer=nil
  jackpotActive=false
  jackpotWinSpoken=false
  lastChance=false
  lastChanceSpinning=false
  lastChanceResult=false
  lastChanceDialogue=nil
  lastChanceHistory=nil
  lastChancePaid=false
end
