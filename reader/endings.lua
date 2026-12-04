-- Best-ending scenes and credits for Vegas Dream (USA).
local function dialogue(v)
  if v.tile(9,2)~=0x30 or v.tile(30,2)~=0x30 or
     v.tile(9,7)~=0x31 or v.tile(30,7)~=0x31 then return nil end
  local lines={}
  for y=3,7 do
    local line=v.text(10,y,20)
    if line~="" then lines[#lines+1]=line end
  end
  return lines
end

local function credits(v)
  if v.ram(0x50)<0x0d or v.tile(0,0)~=0x3c then return nil end
  local rows={}
  for y=0,29 do
    local line=v.text(0,y,32)
    if line~="" then rows[#rows+1]=line end
  end
  local heading=rows[1]
  if not heading then
    return {id="ending-credits",overview="Credits",intro="",full="Credits"}
  end
  local names={}
  for i=2,#rows do names[#names+1]=rows[i] end
  local detail=table.concat(names,". ")
  local full="Credits. "..heading..(detail~="" and (". "..detail) or "")
  return {id="ending-credits",overview="Credits",focus=heading,detail=detail,narrative=true,
    intro=full,full=full,textDelay=140}
end

function readEnding(v)
  if v.ram(0x4f)~=7 then return nil end
  local stage=v.ram(0x50)
  if stage>=5 and stage<=9 then
    if stage==5 then
      return {id="ending-couple",overview="A man in a white suit and a woman in pink stand together against the dark background"}
    elseif stage==6 then
      return {id="ending-car-arrives",overview="A white limousine pulls up from the right"}
    elseif stage<=8 then
      return {id="ending-car-stops",overview="The limousine stops in front of the couple"}
    end
    return {id="ending-car-leaves",overview="The limousine drives off to the left"}
  end
  if stage==0x0c and v.tile(0,0)==0x3c then
    if v.tile(1,14)==0xc0 and v.tile(2,14)==0xc1 and v.tile(6,14)==0xc4 then
      return {id="ending-congratulations",overview="Congratulations. White letters with red shadows fill the screen"}
    end
    return {id="ending-transition",overview="Ending transition",intro="",full="Ending transition"}
  end
  local creditPage=credits(v)
  if creditPage then return creditPage end
  -- The same illustration appears after a qualifying bankroll or the
  -- cartridge's ending shortcut. Its tiles remain outside the text box.
  if v.tile(0,0)==0x3d and v.tile(0,10)==0xa9 and v.tile(0,15)==0x6a then
    local lines=dialogue(v)
    local description="Best ending. A couple relaxes by a blue swimming pool. A glass and a can sit on a table beside them"
    if lines and #lines>0 then
      local detail=table.concat(lines," ")
      local mode=v.workRam(7)
      return {id="best-ending",overview=description,detail=detail,lines=lines,
        delay=(mode & 0x20)~=0 and 0 or mode==0 and 1 or 24}
    end
    return {id="best-ending",overview=description}
  end
end
