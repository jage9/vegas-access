-- Blackjack uses a fixed HUD above a 512-pixel-wide scrolling table.
local ranks={"Ace","2","3","4","5","6","7","8","9","10","Jack","Queen","King"}
-- The small suit immediately below the rank remains visible on overlapping split hands.
local suits={[0x4f]="clubs",[0x80]="spades",[0x4d]="hearts",[0x6e]="diamonds"}
local seats={
  {x=45,y=12,scroll=256,last=60}, {x=36,y=20,scroll=176,last=60},
  {x=12,y=20,scroll=48,last=33}, {x=4,y=12,scroll=0,last=22},
}
-- World X of the left insurance sprite for each seat.
local insuranceSeatByX={[288]=1,[264]=2,[224]=3,[200]=4}
local names,stakes,players,dealer,dealerCount,dealerCandidate,dealerFrames,dealerScore,betting
local insurance,offeredSeat
local startingFunds,settlingFunds,lastChange,payoutPhase
local selection,confirmedAction,pendingHit,rejected,warningFrame
local lastActiveSeat,activeHandIndex,balances,spentActions,insuranceDebited,splitConfirmed
local announcedSlots,announcedDealerCounts,announcedDealerDown
local dealerDrawing,stood,announcedResults,announcedInsurance
local function clearHands()
  players={}
  insurance={}
  offeredSeat=nil
  selection=nil
  confirmedAction=nil
  pendingHit=nil
  rejected=nil
  dealer=nil
  dealerCount=0
  dealerCandidate=nil
  dealerFrames=0
  dealerScore=nil
  payoutPhase=nil
  lastActiveSeat=nil
  activeHandIndex=1
  spentActions={}
  insuranceDebited={}
  splitConfirmed={}
  announcedSlots={}
  announcedDealerCounts={}
  announcedDealerDown=false
  dealerDrawing=false
  stood={}
  announcedResults={}
  announcedInsurance={}
end
function resetBlackjack()
  names={}
  stakes={}
  startingFunds={}
  settlingFunds={}
  lastChange={}
  balances={}
  betting=false
  clearHands()
end
resetBlackjack()

local function tile(v,x,y)
  if x<32 then return v.tile(x,y) end
  return v.tile2(x-32,y)
end
local function visible(x,scroll,width)
  return (8*x-scroll)%512 <= 256-width*8
end
local function cardAt(v,x,y)
  local code=tile(v,x,y)
  if code==0x85 and tile(v,x+1,y)==0x8c then return "face down" end
  if code//16==4 or code//16==6 then
    local rank,suit=ranks[1+code%16],suits[tile(v,x,y+1)]
    if rank and suit then return rank.." of "..suit end
  end
end

-- Score plates replace the chips after a hand is played. The dealer's plate is
-- drawn over the cards. Remember it after the camera moves on to settle wagers.
local function scoreAt(v,x,y,scroll)
  if not visible(x,scroll,4) then return end
  local a,b,c,d=tile(v,x,y),tile(v,x+1,y),tile(v,x+2,y),tile(v,x+3,y)
  if a==0x18 and b==0x1f and c==0x0e and d==0x1b then return "bust" end
  if a==0x3d and b==0x0b and c==0x13 and d==0x3d then return "blackjack" end
  if a==0x3d and d==0x3d and c<10 then
    if b==0x3d then return c end
    if b<3 then return b*10+c end
  end
end

local function updateDealer(v,scroll)
  if not visible(24,scroll,16) then
    dealerCandidate=nil
    return false
  end
  local shown={}
  for x=24,37 do
    local card=cardAt(v,x,14)
    if card then shown[#shown+1]=card end
  end
  local candidate=table.concat(shown,", ")
  if candidate==dealerCandidate then dealerFrames=dealerFrames+1
  else dealerCandidate=candidate; dealerFrames=1 end
  -- While the game moves a card both its old and new tiles can be on screen.
  local changed=false
  if dealerFrames==9 and #shown>0 and #shown>=dealerCount then
    changed=candidate~=dealer
    dealerCount=#shown
    dealer=candidate
  end
  dealerScore=scoreAt(v,28,16,scroll) or dealerScore
  return changed
end

local function sameCards(a,b)
  if not a or not b or #a~=#b then return false end
  for i,card in ipairs(a) do if b[i]~=card then return false end end
  return true
end

local function scanHand(v,seat,y,scroll,hand,splitUpper)
  if not visible(seat.x,scroll,3) or not cardAt(v,seat.x,y) then return end
  -- The fifth card compresses the fan. Read ordered ranks in the layout the
  -- game is showing, retaining known cards while their positions are moving.
  local spacing=3
  for dx=1,2 do
    if visible(seat.x+dx,scroll,3) and cardAt(v,seat.x+dx,y) then spacing=dx; break end
  end
  local cards={}
  for x=seat.x,seat.last,spacing do
    if not visible(x,scroll,3) then break end
    local card=cardAt(v,x,y)
    if not card then break end
    local index=1+(x-seat.x)//spacing
    local known=hand and hand.cards[index]
    if known and known~="face down" and known~=card and not (splitUpper and index==2) then break end
    cards[index]=card
  end
  if #cards>0 then return cards end
end

local function updateHand(v,seat,y,scroll,hand,splitUpper)
  hand=hand or {cards={}}
  local candidate=scanHand(v,seat,y,scroll,hand,splitUpper)
  if candidate then
    if sameCards(candidate,hand.cards) then
      hand.pending=nil
      hand.pendingFrames=0
    elseif sameCards(candidate,hand.pending) then
      hand.pendingFrames=(hand.pendingFrames or 0)+1
    else
      hand.pending=candidate
      hand.pendingFrames=1
    end
    -- Moving cards can briefly leave an old and new rank on the same row.
    -- Commit only after the complete candidate survives the dealer's settle window.
    if hand.pendingFrames>=9 and (#candidate>=#hand.cards or splitUpper) then
      hand.cards={}
      for i,card in ipairs(candidate) do hand.cards[i]=card end
      hand.doubled=hand.doubled or candidate[3]=="face down"
      hand.pending=nil
      hand.pendingFrames=0
    end
  end
  hand.score=scoreAt(v,seat.x-4,y+1,scroll) or hand.score
  return hand
end

local function playerName(roster,i)
  local name=roster[i]
  if not name or name=="" then return "Player "..i end
  for other=1,4 do
    if other~=i and roster[other]==name then return "Player "..i..", "..name end
  end
  return name
end
local function label(i)
  return playerName(names,i)
end

local function money(cents)
  return string.format("$%d.%02d",cents//100,cents%100)
end

local function readMoney(text)
  local dollars,cents=text:match("^(%d+)%.(%d%d)$")
  if dollars then return tonumber(dollars)*100+tonumber(cents) end
end

local function balanceSpeech(i)
  local value=i and balances[i]
  if not value then return nil end
  if value.current and value.visible then return "Balance "..money(value.amount) end
  local shown="Last shown for "..label(i)..": "..money(value.shown)
  if value.current and value.amount~=value.shown then return "Calculated balance "..money(value.amount),shown end
  return shown
end

local function spend(seat,cents,key)
  if not seat or not cents or cents<=0 or spentActions[key] then return end
  local value=balances[seat]
  if value and value.current then value.amount=math.max(0,value.amount-cents) end
  spentActions[key]=true
end

local function acceptActionSpend(action)
  if action and action.choice=="Split" then
    splitConfirmed[action.seat]=true
    spend(action.seat,stakes[action.seat],"split-"..action.seat)
  end
end

local function insuranceText(i)
  if insurance[i]==nil then return "" end
  if not insurance[i] then return label(i)..". Insurance declined" end
  local stake=stakes[i]
  if not dealerScore or not (players[i] and players[i][1] and players[i][1].paid) then
    return label(i)..". Insurance purchased"..(stake and " for "..money(stake//2) or "")
  end
  if dealerScore=="blackjack" then return label(i)..". Insurance wins"..(stake and " "..money(stake) or "") end
  return label(i)..". Insurance loses"..(stake and " "..money(stake//2) or "")
end

local function visibleInsurance(v,scroll)
  local chips={}
  for _,sprite in ipairs(v.sprites) do
    -- The leftmost 8 pixels are clipped. Either half can remain visible at an edge.
    local right=sprite.tile==0x3c
    if sprite.y==145 and sprite.x>=1 and (right or (sprite.tile==0x3a and sprite.x<255)) then
      local x=(sprite.x+scroll-(right and 8 or 0))%512
      local seat=insuranceSeatByX[x]
      if seat and insurance[seat] then chips[seat]=true end
    end
  end
  return chips
end

local function outcome(score,house)
  if score=="bust" then return "Loses" end
  if not score or not house then return nil end
  -- The cartridge can pay a player natural even when the dealer also has one.
  -- Leave that settlement to the bankroll that the game actually displays.
  if score=="blackjack" and house=="blackjack" then return nil end
  if score==house then return "Push" end
  if house=="blackjack" then return "Loses" end
  if score=="blackjack" or house=="bust" or score>house then return "Wins" end
  return "Loses"
end

-- Scores at a decision are calculated only from face-up cards already shown.
local cardValues={}
for i,rank in ipairs(ranks) do
  for _,suit in pairs(suits) do cardValues[rank.." of "..suit]=math.min(i,10) end
end
local function runningTotal(hand)
  local total,aces,count=0,0,0
  for _,card in ipairs(hand.cards) do
    local value=cardValues[card]
    if not value then return end
    total=total+value
    if value==1 then aces=aces+1 end
    count=count+1
  end
  if count<2 then return end
  if aces>0 and total<=11 then return "Soft "..(total+10) end
  return "Total "..total
end

local function resultForHand(hand,house)
  if not hand or #hand.cards==0 then return nil end
  if hand.score then return outcome(hand.score,house) end
  -- The dealer can have a natural before the game posts a player score plate.
  local total=house=="blackjack" and runningTotal(hand)
  if total and not (#hand.cards==2 and total=="Soft 21") then return "Loses" end
end

local function handNet(result,hand,stake)
  if result=="Push" then return 0 end
  if not stake or stake==0 then return nil end
  local wager=hand.doubled and 2*stake or stake
  if result=="Loses" then return -wager end
  if result=="Wins" then return hand.score=="blackjack" and (3*wager//2) or wager end
end

local function rememberSettlement(seat,net)
  if not startingFunds[seat] then return end
  local round=settlingFunds[seat] or {start=startingFunds[seat]}
  if net~=nil then round.spoken=(round.spoken or 0)+net end
  settlingFunds[seat]=round
end

local function handText(hand,seat,score)
  local parts={table.concat(hand.cards,", ")}
  if hand.doubled then
    parts[#parts+1]=stakes[seat] and ("Doubled wager "..money(2*stakes[seat])) or "Double down"
  end
  local result=hand.paid and resultForHand(hand,dealerScore)
  if score=="bust" then parts[#parts+1]="Bust"
  elseif score=="blackjack" then parts[#parts+1]="Blackjack"
  elseif score then parts[#parts+1]="Total "..score end
  if result then
    local net=handNet(result,hand,stakes[seat])
    if net and net~=0 then result=result.." "..money(math.abs(net)) end
    parts[#parts+1]=result
  end
  return table.concat(parts,". ")
end

local hasSplit
local function reportPlayer(i,decision)
  local p=players[i]
  if not p or not p[1] then return "" end
  -- The decision prompt already identifies the player before its menu.
  local prefix=decision and "" or label(i)
  if hasSplit(p) then
    if prefix~="" then prefix=prefix..". " end
    if stakes[i] then prefix=prefix.."Split wager "..money(stakes[i]).." per hand. " end
    return prefix.."First hand: "..handText(p[1],i,p[1].score)..". Second hand: "..handText(p[2],i,p[2].score)
  end
  return (prefix~="" and prefix..": " or "")..handText(p[1],i,p[1].score)
end

local function dealerText()
  if not dealer then return "" end
  local text="Dealer: "..dealer
  if dealerScore=="bust" then return text..". Dealer busts" end
  if dealerScore=="blackjack" then return text..". Dealer blackjack" end
  return dealerScore and (text..". Dealer total "..dealerScore) or text
end

local function visibleCards(v,x,y,last,scroll)
  local cards={}
  -- Each card's rank and suit are in the same tile column. Scan every visible
  -- column so a compressed fan or a clipped tail cannot skip a card.
  for pos=x,last do
    if visible(pos,scroll,1) then
      local card=cardAt(v,pos,y)
      if card then cards[#cards+1]=card end
    end
  end
  return cards
end

-- The shared screen reader asks this function only on T. Report cards currently
-- inside the viewport; never use retained off-screen hand state or amounts from
-- an earlier wager screen as if they were still visible.
local function publicTableInfo(v,scroll,active,visibleMoney,visibleBet)
  local parts={"Blackjack table"}
  local house=visibleCards(v,24,14,37,scroll)
  if #house>0 then parts[#parts+1]="Dealer: "..table.concat(house,", ") end
  local dealerTotal=scoreAt(v,28,16,scroll)
  if dealerTotal=="bust" then parts[#parts+1]="Dealer busts"
  elseif dealerTotal=="blackjack" then parts[#parts+1]="Dealer blackjack"
  elseif dealerTotal then parts[#parts+1]="Dealer total "..dealerTotal end
  for i,seat in ipairs(seats) do
    local player=players[i]
    local split=player and player[2] and #player[2].cards>=2
    for h=1,(split and 2 or 1) do
      local y=seat.y+(h==2 and 2 or 0)
      local cards=visibleCards(v,seat.x,y,seat.last,scroll)
      local score=scoreAt(v,seat.x-4,y+1,scroll)
      if #cards>0 or score then
        local owner=playerName(names,i)
        if split then owner=owner..(h==2 and ", second hand" or ", first hand") end
        local line=owner
        if #cards>0 then line=line..": "..table.concat(cards,", ") end
        if score=="bust" then line=line..". Bust"
        elseif score=="blackjack" then line=line..". Blackjack"
        elseif score then line=line..". Total "..score end
        parts[#parts+1]=line
      end
    end
  end
  if active and readMoney(visibleMoney or "") and readMoney(visibleBet or "") then
    parts[#parts+1]=playerName(names,active)..". Money $"..visibleMoney..". Bet $"..visibleBet
  end
  -- Insurance chips are public only while their sprites remain in view. The
  -- offer text is deliberately not repeated here, and no retained chip is
  -- reported after the camera or round removes it.
  local chips=visibleInsurance(v,scroll)
  for i=1,4 do
    if chips[i] then
      local stake=stakes[i]
      parts[#parts+1]=label(i)..". Insurance bet"..(stake and " "..money(stake//2) or "")
    end
  end
  return table.concat(parts,". ")
end

local function dealerCards()
  local cards={}
  for card in (dealer or ""):gmatch("[^,]+") do
    card=card:match("^%s*(.-)%s*$")
    if card~="" then cards[#cards+1]=card end
  end
  return cards
end

local function publicDealerText()
  local cards=dealerCards()
  if #cards==0 then return "" end
  return "Dealer: "..table.concat(cards,", ")
end

local function copyHand(hand)
  if not hand then return nil end
  local result={cards={},score=hand.score,doubled=hand.doubled,paid=hand.paid}
  for i,card in ipairs(hand.cards or {}) do result.cards[i]=card end
  return result
end

hasSplit=function(player)
  return player and player[2] and #player[2].cards>=2
end

local function copySlots(source)
  local copy={}
  for seat=1,4 do
    copy[seat]={}
    for hand=1,2 do
      copy[seat][hand]={}
      for index,card in pairs((source[seat] and source[seat][hand]) or {}) do
        copy[seat][hand][index]=card
      end
    end
  end
  return copy
end

local function snapshotState()
  local state={active=lastActiveSeat,handIndex=activeHandIndex or 1,
    dealer=dealerCards(),dealerScore=dealerScore,players={},names={},insurance={},stakes={},
    confirmed=confirmedAction,announcedSlots=copySlots(announcedSlots or {}),
    announcedDealerCounts={},announcedDealerDown=announcedDealerDown}
  for card,count in pairs(announcedDealerCounts or {}) do state.announcedDealerCounts[card]=count end
  for i=1,4 do
    state.names[i]=names[i]
    state.insurance[i]=insurance[i]
    state.stakes[i]=stakes[i]
    local p=players[i]
    if p then state.players[i]={copyHand(p[1]),copyHand(p[2])} end
  end
  return state
end

local function stateHandText(v,scroll,state)
  local i=state.active
  local player=state.players[i]
  if not player then return end
  local split=hasSplit(player)
  local h=split and state.handIndex or 1
  local hand=player[h]
  if not hand or #hand.cards==0 then return end
  local owner=playerName(state.names,i)
  if split then owner=owner..(h==2 and ". Second hand" or ". First hand") end
  local seat=seats[i]
  local score=scoreAt(v,seat.x-4,seat.y+1+(h-1)*2,scroll)
  return owner..". "..handText(hand,i,score)
end


local function cardChanges(current,previous)
  local parts={}
  previous=previous or {dealer={},players={},names={},insurance={},stakes={}}
  for i=1,4 do
    local newHands=current.players[i] or {}
    local split=hasSplit(newHands)
    local oldSeatSlots={}
    for h=1,2 do
      oldSeatSlots[h]={}
      for index,card in pairs(current.announcedSlots[i][h]) do oldSeatSlots[h][index]=card end
    end
    for h=1,2 do
      local hand=newHands[h]
      if h==2 and not split then hand=nil end
      local slots=current.announcedSlots[i][h]
      local oldSlots=oldSeatSlots[h]
      local highest=0
      for index in pairs(oldSlots) do if index>highest then highest=index end end
      for index,card in ipairs((hand and hand.cards) or {}) do
        if slots[index]~=card then
          local movedCard=false
          if card~="face down" and index<=highest then
            for otherIndex,oldCard in pairs(oldSlots) do
              if otherIndex~=index and oldCard==card then movedCard=true; break end
            end
          end
          if card~="face down" and h==2 and index==1 then
            for _,oldCard in pairs(oldSeatSlots[1]) do
              if oldCard==card then movedCard=true; break end
            end
          end
          if not movedCard then
            if pendingHit and pendingHit.seat==i and pendingHit.hand==h and index>pendingHit.cardCount then
              parts[#parts+1]=card
            else
              local owner=playerName(current.names,i)
              if split then owner=owner..(h==2 and ". Second hand" or ". First hand") end
              parts[#parts+1]=owner..". "..card
            end
            slots[index]=card
          end
          if movedCard and h==2 and index==1 then slots[index]=card end
        end
      end
    end
  end
  local nowDealerCounts={}
  local newDealerCards={}
  local faceDown=false
  for _,card in ipairs(current.dealer or {}) do
    if card=="face down" then
      faceDown=true
      if not current.announcedDealerDown then newDealerCards[#newDealerCards+1]=card end
      current.announcedDealerDown=true
    elseif card~="face down" then
      nowDealerCounts[card]=(nowDealerCounts[card] or 0)+1
      if nowDealerCounts[card]>(current.announcedDealerCounts[card] or 0) then
        newDealerCards[#newDealerCards+1]=card
      end
    end
  end
  if #newDealerCards>0 then
    -- The opening deal alternates between players and dealer. Once the hole
    -- card turns up, all subsequent draws belong to the dealer.
    local reveal=not faceDown and (current.announcedDealerDown or #current.dealer>=2)
    parts[#parts+1]=(reveal and dealerDrawing and "" or "Dealer: ")..table.concat(newDealerCards,", ")
    if reveal then dealerDrawing=true end
  end
  for card,count in pairs(nowDealerCounts) do
    current.announcedDealerCounts[card]=math.max(count,current.announcedDealerCounts[card] or 0)
  end
  announcedSlots=copySlots(current.announcedSlots)
  announcedDealerCounts={}
  for card,count in pairs(current.announcedDealerCounts) do announcedDealerCounts[card]=count end
  announcedDealerDown=current.announcedDealerDown
  local action=current.confirmed
  if action and action~=previous.confirmed then
    local owner=playerName(current.names,action.seat)
    if action.split then owner=owner..(action.hand==2 and ", second hand" or ", first hand") end
    local stake=current.stakes[action.seat]
    if action.choice=="Stand" then
      local hand=(current.players[action.seat] or {})[action.hand]
      local total=hand and runningTotal(hand)
      parts[#parts+1]=owner.." stands"..(total and (" with "..total:lower():gsub("^total ","")) or "")
      stood[action.seat]=stood[action.seat] or {}
      stood[action.seat][action.hand]=total~=nil
    elseif action.choice=="Hit" then
      parts[#parts+1]="Hit"
      pendingHit=action
    elseif action.choice=="Split" then
      parts[#parts+1]=owner.." splits"..(stake and (". "..money(stake).." per hand") or "")
    elseif action.choice=="Double Down" then
      parts[#parts+1]=owner.." doubles down"..(stake and (". Wager "..money(2*stake)) or "")
    end
  end
  if current.dealerScore and current.dealerScore~=previous.dealerScore then
    if current.dealerScore=="bust" then parts[#parts+1]="Dealer busts"
    elseif current.dealerScore=="blackjack" then parts[#parts+1]="Dealer blackjack"
    else parts[#parts+1]="Dealer total "..current.dealerScore end
  end
  for i=1,4 do
    local oldHands=(previous.players[i] or {})
    local newHands=(current.players[i] or {})
    for h=1,(hasSplit(newHands) and 2 or 1) do
      local before,after=oldHands[h],newHands[h]
      if after and #after.cards>0 then
        local owner=playerName(current.names,i)
        if hasSplit(newHands) then owner=owner..(h==2 and ", second hand" or ", first hand") end
        local result=after.paid and resultForHand(after,current.dealerScore)
        local score=after.score
        local newScore=score and (not before or score~=before.score)
        if result and not (announcedResults[i] and announcedResults[i][h]) then
          local net=handNet(result,after,current.stakes[i])
          local verb=result=="Push" and "pushes" or result:lower()
          local line=owner.." "..verb..(net and net~=0 and (" "..money(math.abs(net))) or "")
          if newScore and score=="bust" then line="Bust. "..line
          elseif newScore and score=="blackjack" then line="Blackjack. "..line
          elseif newScore and not (stood[i] and stood[i][h]) then line=line.." with "..score end
          parts[#parts+1]=line
          announcedResults[i]=announcedResults[i] or {}
          announcedResults[i][h]=true
          rememberSettlement(i,net)
        elseif newScore and not (announcedResults[i] and announcedResults[i][h]) and not (stood[i] and stood[i][h]) then
          if score=="bust" then parts[#parts+1]=owner.." busts"
          else parts[#parts+1]=owner..". "..(score=="blackjack" and "Blackjack" or ("Total "..score)) end
        end
      end
    end
    local paid=newHands[1] and newHands[1].paid and current.dealerScore
    local phase=current.insurance[i] and (paid and "settled" or "purchased") or "declined"
    if current.insurance[i]~=nil and phase~=announcedInsurance[i] then
      announcedInsurance[i]=phase
      local owner=playerName(current.names,i)
      if not current.insurance[i] then
        parts[#parts+1]=owner..". Insurance declined"
      elseif not paid then
        local stake=current.stakes[i]
        parts[#parts+1]=owner..". Insurance purchased"..(stake and " for "..money(stake//2) or "")
      elseif current.dealerScore=="blackjack" then
        local stake=current.stakes[i]
        parts[#parts+1]=owner..". Insurance wins"..(stake and " "..money(stake) or "")
        rememberSettlement(i,stake)
      else
        local stake=current.stakes[i]
        parts[#parts+1]=owner..". Insurance loses"..(stake and " "..money(stake//2) or "")
        rememberSettlement(i,stake and -(stake//2))
      end
    end
  end
  return table.concat(parts,". ")
end

local function attachState(v,scroll,s,active)
  -- The camera also crosses empty seats on its way to the dealer.
  local player=players[active]
  if player and player[1] and #player[1].cards>0 then lastActiveSeat=active end
  for _,value in pairs(balances) do value.visible=false end
  if dealerScore then
    for _,value in pairs(balances) do value.current=false end
  end
  local state=snapshotState()
  s._bj=state
  s.hand=stateHandText(v,scroll,state)
  s.dealer=publicDealerText()
  s.balance,s.lastShownBalance=balanceSpeech(active or state.active)
  return s
end

local actionLabels={HIT="Hit",STAND="Stand",SPLIT="Split",["DOUBLE DOWN"]="Double Down"}
local function actionMenu(v)
  local actions={}
  for y=3,7 do
    local label=actionLabels[v.text(15,y,13)]
    if label then actions[#actions+1]=label
    elseif #actions>0 then break end
  end
  if #actions>=2 and actions[#actions]=="Stand" then return actions end
end

function readBlackjack(v)
  if v.tile(0,10)~=0x90 or v.tile(0,12)~=0xb1 or v.tile(0,14)~=0xb3 or v.tile(0,28)~=0xa3 then return nil end
  local scroll=v.scrollX()
  local active
  for i,seat in ipairs(seats) do if seat.scroll==scroll then active=i end end
  local wager=v.rows[6]:find("MONEY",1,true) and v.rows[7]:find("BET",1,true)
  local offer=v.rows[5]:find("INSURANCE?",1,true)
  local noMoney=v.rows[7]:find("NO MONEY",1,true)
  if noMoney then
    local attempted=selection or confirmedAction
    rejected=rejected or ((attempted and attempted.choice..". " or "").."No money")
    warningFrame=v.frame
    selection=nil
    confirmedAction=nil
  end
  if rejected then
    -- The warning flashes. Keep its spoken state until the normal HUD returns.
    local buttons=offer and v.rows[7]:find("YES",1,true) and v.rows[8]:find("NO",1,true)
    if noMoney or (v.frame-warningFrame<40 and not (wager or actionMenu(v) or buttons)) then
      local result=attachState(v,scroll,{id="blackjack-no-money",overview=rejected},active)
      result.tableInfo=function() return publicTableInfo(v,scroll,active) end
      return result
    end
    rejected=nil
  end
  if wager then
    if not betting then clearHands() end
    betting=true
    local name=v.text(10,3,20)
    local amount=v.text(17,6,13)
    local balance=v.text(17,5,13)
    if active and name~="" then
      names[active]=name
      local cash,bet=readMoney(balance),readMoney(amount)
      if cash and bet then
        balances[active]={amount=cash,shown=cash,current=true,visible=true}
        stakes[active]=bet
        startingFunds[active]=cash+bet
        local round=settlingFunds[active]
        if round then
          local net=cash+bet-round.start
          lastChange[active]={net=net,spoken=round.spoken}
          settlingFunds[active]=nil
        end
      end
    end
    local detail="Money $"..balance..". Bet $"..amount
    local change=lastChange[active]
    local roundSummary=""
    if change and amount=="0.00" then
      local net=change.net
      roundSummary=net==0 and "Round balance unchanged" or (net>0 and "Round gain " or "Round loss ")..money(math.abs(net))
    end
    local focus=v.moneyColumn()
    local owner=active and label(active) or name
    local visibleFunds=readMoney(amount)==0 and ("Money $"..balance) or detail
    local result={id="blackjack-bet",overview=owner,
      focus=focus,detail=visibleFunds,balance="Balance $"..balance,
      wager={amount=amount,remaining=balance},help="Set your bet, then press A to deal."}
    result.tableInfo=function()
      local info=publicTableInfo(v,scroll,active,balance,amount)
      return roundSummary~="" and (roundSummary..". "..info) or info
    end
    local column=focus and ". "..focus or ""
    local wagerText=visibleFunds..column
    result.intro=owner..". "..wagerText
    -- On an explicit repeat at the next wager, put the credited result first.
    result.full=(roundSummary~="" and (roundSummary..". ") or "").."Blackjack. "..owner..". "..detail..column
    if roundSummary~="" and not change.reported then
      result.changes=function(previous)
        change.reported=true
        if previous and previous.wager and previous.overview==owner and previous.id==result.id then return end
        local credited="Balance $"..balance..column
        if change.spoken==change.net then return owner..". "..credited end
        -- Simultaneous naturals can resolve differently from the usual rules.
        -- Use the actual change on the MONEY display for the remaining result.
        if change.spoken==nil and change.net~=0 then
          return owner..(change.net>0 and " wins " or " loses ")..money(math.abs(change.net))..". "..credited
        end
        return roundSummary..". "..owner..". "..credited
      end
    end
    return result
  end
  betting=false
  if v.rows[6]:find("PASS GAME?",1,true) then
    local prompt="Pass game? A yes. B no"
    local balance=v.text(17,5,13)
    local amount=v.text(17,6,13)
    local result={id="blackjack-pass",overview=prompt,help="NES A confirms yes. NES B confirms no."}
    if readMoney(balance) then
      result.balance="Balance $"..balance
      result.full=prompt..". Money $"..balance..(readMoney(amount) and ". Bet $"..amount or "")
    else
      result.full=prompt
    end
    result.intro=prompt
    return result
  end

  if offeredSeat and (not offer or (active and active~=offeredSeat)) then
    -- The game marks a purchased insurance chip in the seat's wager record.
    -- Read the player's answer only after the offer has closed or moved on.
    local seat=offeredSeat
    insurance[seat]=(v.workRam(0x1100+0x60*(seat-1)) & 0x40)~=0
    if insurance[seat] and not insuranceDebited[seat] then
      spend(seat,stakes[seat] and stakes[seat]//2,"insurance-"..seat)
      insuranceDebited[seat]=true
    end
    offeredSeat=nil
  end
  local settled=updateDealer(v,scroll)
  -- On this cartridge, phase 4 advances to 5 when it moves/removes this
  -- hand's chips or returns a push. Empty places skip straight from 1 to 5.
  local mode=v.ram(0xa8)
  -- The bar challenge uses its own payout handler before returning to dialogue.
  local paying=mode==5 or (mode==2 and v.workRam(0x100)==0x11 and v.workRam(0x101)==4)
  local phase=paying and v.workRam(0x1000) or nil
  local payingHand
  if phase==5 and payoutPhase==4 and active and v.ram(0x55)==active-1 then
    payingHand=1+v.workRam(0x1007)
  end
  payoutPhase=phase
  local sections={dealerText()}
  for i,seat in ipairs(seats) do
    local p=players[i] or {}
    local lower=updateHand(v,seat,seat.y+2,scroll,p[2])
    if lower then p[2]=lower end
    if hasSplit(p) then
      splitConfirmed[i]=true
      spend(i,stakes[i],"split-"..i)
    end
    -- Splitting replaces the second card in the original hand.
    p[1]=updateHand(v,seat,seat.y,scroll,p[1],hasSplit(p))
    if i==active and payingHand and p[payingHand] then p[payingHand].paid=true end
    if p[1] and p[1].doubled then spend(i,stakes[i],"double-"..i.."-1") end
    if p[2] and p[2].doubled then spend(i,stakes[i],"double-"..i.."-2") end
    players[i]=p
    if p[1] and #p[1].cards>0 and dealerScore and not settlingFunds[i] then rememberSettlement(i) end
    sections[i+1]=reportPlayer(i)
    sections[i+5]=insuranceText(i)
  end
  if active and offer then
    offeredSeat=active
    local name=v.text(12,2,18)
    if name~="" then names[active]=name end
    -- The insurance sign itself only shows the decision and its buttons; the
    -- half-wager amount is not printed on this screen. Keep the prompt public.
    local menu="Insurance? A yes. B no"
    local result={id="blackjack-insurance-"..active,overview="Blackjack. "..label(active)..". "..menu,
      detail=dealerText()..". "..reportPlayer(active,true),sections=sections,
      help="NES A confirms yes. NES B confirms no. R repeats the last announcement."}
    result=attachState(v,scroll,result,active)
    result.intro=label(active)..". "..menu
    -- R repeats the live decision only while the insurance sign is visible;
    -- do not make the full card/bankroll description a prompt.
    result.repeatPrompt=menu
    result.repeatWhileVisible=true
    result.tableInfo=function() return menu..". "..publicTableInfo(v,scroll,active) end
    return result
  end
  local actions=actionMenu(v)
  if actions and active then
    local name=v.text(12,2,18)
    if name~="" then names[active]=name end
    local p=players[active]
    local which=""
    if hasSplit(p) then
      -- The cursor object tracks the upper/lower row even while its glove blinks.
      local hand=v.workRam(0x1007)
      activeHandIndex=hand==1 and 2 or 1
      which=({[0]=". First hand",[1]=". Second hand"})[hand] or ". Split hands"
    else
      activeHandIndex=1
    end
    local menu=#actions==2 and "Hit or Stand" or table.concat(actions,", ")
    local acceptedAction=selection and #actions==2 and
      (selection.choice=="Split" or selection.choice=="Double Down")
    if acceptedAction then
      confirmedAction=selection
      acceptActionSpend(confirmedAction)
      selection=nil
    else
      confirmedAction=nil
    end
    local focus=actions[1+v.ram(0x6e8)]
    if focus and (not selection or selection.seat~=active or selection.hand~=activeHandIndex or selection.choice~=focus) then
      selection={seat=active,hand=activeHandIndex,choice=focus,split=hasSplit(p),
        caption=label(active)..which..". "..focus.." selected"}
    end
    if selection and selection.choice=="Hit" then
      local hand=p[activeHandIndex]
      selection.cardCount=hand and #hand.cards or 0
      -- A fast second hit can be selected while the previous card is still landing.
      if pendingHit and pendingHit.seat==active and pendingHit.hand==activeHandIndex then
        selection.cardCount=math.max(selection.cardCount,pendingHit.cardCount+1)
      end
    end
    local detail=reportPlayer(active,true)
    if acceptedAction then detail=confirmedAction.caption..". "..detail end
    if sections[1]~="" then detail=detail..". "..sections[1] end
    if sections[active+5]~="" then detail=detail..". "..sections[active+5] end
    local result={id="blackjack-choice-"..active..which,overview="Blackjack. "..label(active)..which..". "..menu,
      focus=focus,detail=detail,sections=sections,
      help="Up or Down selects an action. NES A confirms. H reads your hand. D reads the dealer. R repeats the last announcement."}
    result=attachState(v,scroll,result,active)
    result.intro=label(active)..which..". "..menu
    result.tableInfo=function()
      return publicTableInfo(v,scroll,active)..". "..menu..(focus and (". "..focus.." selected") or "")
    end
    result.changes=function(previous)
      -- A hit card can settle after the menu returns. Announce its delta here too.
      local state=result._bj
      local delta=cardChanges(state,previous and previous._bj)
      local entering=not previous or previous.id~=result.id or previous.overview~=result.overview
      local moved=not entering and result.focus and result.focus~=previous.focus
      local waitingForCard=false
      if pendingHit then
        if pendingHit.seat==active and pendingHit.hand==state.handIndex then
          local hand=state.players[active][state.handIndex]
          pendingHit.menuFrame=pendingHit.menuFrame or v.frame
          -- Keep the menu available if the visible card cannot be decoded.
          waitingForCard=(not hand or #hand.cards<=pendingHit.cardCount) and v.frame-pendingHit.menuFrame<24
          if not waitingForCard then
            pendingHit=nil
            local prompt=moved and (result.focus..". "..menu) or menu
            return delta~="" and (delta..". "..prompt) or prompt
          end
        else
          pendingHit=nil
        end
      end
      if entering then
        if waitingForCard then return delta end
        if delta~="" then return delta..". "..result.intro end
        return result.intro,not (previous and (previous.lines or previous.narrative))
      end
      if moved then
        if delta~="" then return delta..". "..result.focus end
        return result.focus,previous.focus~=nil
      end
      return delta
    end
    return result
  end
  -- The game closes the menu when it accepts the highlighted action.
  if selection then confirmedAction=selection; selection=nil end
  acceptActionSpend(confirmedAction)
  sections[10]=confirmedAction and confirmedAction.caption or ""
  local summary={}
  for _,section in ipairs(sections) do if section~="" then summary[#summary+1]=section end end
  local result={id="blackjack-reveal",overview="Blackjack table",detail=table.concat(summary,". "),
    sections=sections,changesOnly=true,delay=(settled or payingHand) and 0 or 9,textDelay=9}
  result.tableInfo=function() return publicTableInfo(v,scroll,active) end
  result=attachState(v,scroll,result,active)
  -- Automatic prompts queue behind the deal or result. Player navigation
  -- and explicit information keys can still interrupt them.
  result.narrative=true
  -- Card events drive automatic speech. T reads the visible table on demand.
  local state=result._bj
  result.changes=function(previous) return cardChanges(state,previous and previous._bj) end
  result.intro=""
  return result
end
