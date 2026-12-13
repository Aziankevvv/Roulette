-- Roulette fuer CC: Tweaked und BlackjackMP-Banking. Siehe README.md.
local CONFIG = {
  bankServer = 6829,
  atm = "casino_1", -- Muss mit der ATM-Kennung des Banking-Servers uebereinstimmen.
  monitor = "top",
  controlMonitor = nil, -- nil: auto-detect a second monitor; or specify its side/name
  modem = "back",
  speaker = nil, -- nil: angeschlossenen Speaker automatisch suchen
  minChip = 1,
  maxTotal = 1000, -- Hoechste Gesamtsumme pro Spieler und Runde
  maxPlayers = 4,
  bankTimeout = 8,
  journal = "roulette_offen.txt",
}

local C = colors
local mon = peripheral.wrap(CONFIG.monitor)
if not mon or peripheral.getType(CONFIG.monitor) ~= "monitor" then
  error("Advanced game monitor missing at " .. CONFIG.monitor, 0)
end
if not mon.isColor() then error("Please use an Advanced Monitor for the table.", 0) end
local controlName=CONFIG.controlMonitor
if not controlName then
  for _,name in ipairs(peripheral.getNames()) do
    if name~=CONFIG.monitor and peripheral.getType(name)=="monitor" then
      if controlName then error("Multiple control monitors found. Set CONFIG.controlMonitor to the correct name.",0) end
      controlName=name
    end
  end
end
if not controlName or controlName==CONFIG.monitor or peripheral.getType(controlName)~="monitor" then
  error("Connect a second Advanced Monitor for login, or set CONFIG.controlMonitor.",0)
end
local control=peripheral.wrap(controlName)
if not control or not control.isColor() then error("The control monitor must be an Advanced Monitor.",0) end
control.setTextScale(0.5)
local CW,CH=control.getSize()
if CW<15 or CH<10 then error("Control monitor must be at least 15 x 10 characters at scale 0.5.",0) end
if peripheral.getType(CONFIG.modem) ~= "modem" then
  error("Modem missing at " .. CONFIG.modem, 0)
end
mon.setTextScale(0.5)
local W,H = mon.getSize()
if W < 90 or H < 28 then
  error("Game monitor too small: minimum 90 x 28 at 0.5, found " .. W .. " x " .. H, 0)
end
if fs.exists(CONFIG.journal) then
  error("Unresolved bank transaction in " .. CONFIG.journal .. ". Check it manually; see README.md.", 0)
end
rednet.open(CONFIG.modem)
local speaker = CONFIG.speaker and peripheral.wrap(CONFIG.speaker) or nil
if not speaker and peripheral.find then speaker=peripheral.find("speaker") end
local function sound(instrument,volume,pitch)
  if speaker then pcall(speaker.playNote,instrument,volume,pitch) end
end

local wheel = {0,32,15,19,4,21,2,25,17,34,6,27,13,36,11,30,8,23,10,5,24,16,33,1,20,14,31,9,22,18,29,7,28,12,35,3,26}
local red = {}
for _,n in ipairs({1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36}) do red[n]=true end
local function numberColor(n)
  if n==0 then return C.green end
  return red[n] and C.red or C.black
end
local function wins(bet,n)
  local k=bet.kind
  if k=="number" then return n==bet.value,36 end
  if n==0 then return false,0 end
  if k=="column" then return (n-1)%3+1==bet.value,3 end
  if k=="dozen" then return math.floor((n-1)/12)+1==bet.value,3 end
  if k=="low" then return n<=18,2 end
  if k=="high" then return n>=19,2 end
  if k=="even" then return n%2==0,2 end
  if k=="odd" then return n%2==1,2 end
  if k=="red" then return red[n]==true,2 end
  if k=="black" then return not red[n],2 end
  return false,0
end

-- Breite und Hoehe werden aus der Monitoraufloesung berechnet.
local wheelW=math.max(30,math.floor(W*0.34))
wheelW=math.min(wheelW,W-57)
local cellW=math.floor((W-wheelW-2)/14)
local zeroW,columnW=cellW,cellW
local boardW=cellW*12+zeroW+columnW
local bx=wheelW+2+math.floor((W-wheelW-1-boardW)/2)
local rowH=math.max(2,math.floor((H-10)/6))
local controlH=rowH
local boardY=4
local dozenY=boardY+rowH*3
local infoY=dozenY+rowH*2
local controlY=infoY+1
local statusY=controlY+controlH
local wheelRX=math.floor((wheelW-4)/2)
local wheelRY=math.min(math.floor(wheelRX*0.8),math.floor((H-12)/2))
local wheelCX=math.floor((wheelW+1)/2)
local wheelCY=math.floor((H-4)/2)
local TWO_PI=2*math.pi
local hex="0123456789abcdef"
local buttons={}
local uiButtons={}
local players={}
local sessions={}
local current=nil
local bets={}
local total=0
local chip=CONFIG.minChip
local mode=nil
local screen="menu"
local status="Choose a game mode"
local input=""
local account=nil -- Konto der gerade ausgeworfenen Karte, bis die Anmeldung beendet ist
local result=nil
local rotation,ballAngle=0,nil

local function rect(x,y,w,h,bg)
  if w<=0 or h<=0 then return end
  mon.setBackgroundColor(bg)
  for yy=y,y+h-1 do mon.setCursorPos(x,yy); mon.write(string.rep(" ",w)) end
end
local function label(x,y,w,s,fg,bg)
  if y<1 or y>H or w<=0 then return end
  s=tostring(s):sub(1,w)
  mon.setCursorPos(x+math.floor((w-#s)/2),y)
  mon.setBackgroundColor(bg); mon.setTextColor(fg); mon.write(s)
end
local font={
  ["0"]={"111","101","101","101","111"}, ["1"]={"010","110","010","010","111"},
  ["2"]={"111","001","111","100","111"}, ["3"]={"111","001","111","001","111"},
  ["4"]={"101","101","111","001","001"}, ["5"]={"111","100","111","001","111"},
  ["6"]={"111","100","111","101","111"}, ["7"]={"111","001","010","010","010"},
  ["8"]={"111","101","111","101","111"}, ["9"]={"111","101","111","001","111"},
  A={"010","101","111","101","101"}, B={"110","101","110","101","110"},
  C={"011","100","100","100","011"}, D={"110","101","101","101","110"},
  E={"111","100","110","100","111"}, F={"111","100","110","100","100"},
  G={"011","100","101","101","011"}, H={"101","101","111","101","101"},
  I={"111","010","010","010","111"}, J={"001","001","001","101","010"},
  K={"101","101","110","101","101"}, L={"100","100","100","100","111"},
  M={"101","111","111","101","101"}, N={"101","111","111","111","101"},
  O={"010","101","101","101","010"}, P={"110","101","110","100","100"},
  Q={"010","101","101","111","011"}, R={"110","101","110","101","101"},
  S={"011","100","010","001","110"}, T={"111","010","010","010","010"},
  U={"101","101","101","101","111"}, V={"101","101","101","101","010"},
  W={"101","101","111","111","101"}, X={"101","101","010","101","101"},
  Y={"101","101","010","010","010"}, Z={"111","001","010","100","111"},
  ["-"]={"000","000","111","000","000"}, ["+"]={"000","010","111","010","000"},
  [":"]={"0","1","0","1","0"}, [" "]={"0","0","0","0","0"},
}
local function colorDigit(c)
  local i=0
  while c>1 do c=c/2; i=i+1 end
  return hex:sub(i+1,i+1)
end
-- Wenn Platz ist, Beschriftungen als gut lesbare Pixelbuchstaben zeichnen.
local function bigLabel(x,y,w,h,s,fg,bg)
  s=tostring(s):upper()
  local rawWidth=0
  for i=1,#s do
    local f=font[s:sub(i,i)]
    if not f then return false end
    rawWidth=rawWidth+#f[1]+(i>1 and 1 or 0)
  end
  if rawWidth==0 then return false end
  local scale=math.min(math.floor(h/5),math.floor(w/rawWidth),3)
  if scale<1 then return false end
  local xx=x+math.floor((w-rawWidth*scale)/2)
  local yy=y+math.floor((h-5*scale)/2)
  for line=1,5 do
    local bits={}
    for i=1,#s do
      if i>1 then bits[#bits+1]=string.rep(colorDigit(bg),scale) end
      local pattern=font[s:sub(i,i)][line]
      for j=1,#pattern do
        bits[#bits+1]=string.rep(colorDigit(pattern:sub(j,j)=="1" and fg or bg),scale)
      end
    end
    local back=table.concat(bits)
    for repeatY=0,scale-1 do
      mon.setCursorPos(xx,yy+(line-1)*scale+repeatY)
      mon.blit(string.rep(" ",#back),string.rep(colorDigit(fg),#back),back)
    end
  end
  return true
end
local function button(x,y,w,h,s,bg,fg,action,data)
  rect(x,y,w,h,bg)
  if not bigLabel(x,y,w,h,s,fg,bg) then label(x,y+math.floor((h-1)/2),w,s,fg,bg) end
  if action then buttons[#buttons+1]={x=x,y=y,w=w,h=h,action=action,data=data} end
end
local function angle(y,x)
  if x>0 then return math.atan(y/x) end
  if x<0 and y>=0 then return math.atan(y/x)+math.pi end
  if x<0 then return math.atan(y/x)-math.pi end
  return y>=0 and math.pi/2 or -math.pi/2
end
local function digit(c)
  return colorDigit(c)
end
local function drawWheel(rot,ball,radius)
  local px,py
  if ball then
    px=math.floor(math.cos(ball)*wheelRX*radius+0.5)
    py=math.floor(math.sin(ball)*wheelRY*radius+0.5)
  end
  local spokes={}
  for i=0,3 do
    local a=rot+i*math.pi/2
    spokes[math.floor(math.sin(a)*wheelRY*0.39+0.5)..":"..math.floor(math.cos(a)*wheelRX*0.39+0.5)]=true
  end
  for dy=-wheelRY,wheelRY do
    local chars,fgs,bgs={},{},{}
    for dx=-wheelRX,wheelRX do
      local r=math.sqrt((dx/wheelRX)^2+(dy/wheelRY)^2)
      local bg,ch,fg=C.green," ",C.white
      if r<=1 then
        if r>0.90 then bg=C.brown
        elseif r>0.62 then
          local a=(angle(dy/wheelRY,dx/wheelRX)-rot)%TWO_PI
          bg=numberColor(wheel[math.floor(a/TWO_PI*37+0.5)%37+1])
        elseif r>0.48 then bg=C.orange
        elseif r>0.18 then bg=C.brown
        else bg=C.yellow end
      end
      if spokes[dy..":"..dx] then bg,ch,fg=C.brown,"+",C.yellow end
      if px==dx and py==dy then bg,ch,fg=C.lightGray,"o",C.white end
      chars[#chars+1],fgs[#fgs+1],bgs[#bgs+1]=ch,digit(fg),digit(bg)
    end
    mon.setCursorPos(wheelCX-wheelRX,wheelCY+dy)
    mon.blit(table.concat(chars),table.concat(fgs),table.concat(bgs))
  end
end
local function header(s)
  rect(1,1,W,2,C.black)
  label(1,1,W,"R O U L E T T E   |   EUROPEAN   |   0 - 36",C.yellow,C.black)
  label(1,2,W,s,C.white,C.black)
end
local function totalFor(kind,value)
  local n=0
  for _,b in ipairs(bets) do if b.kind==kind and b.value==value then n=n+b.amount end end
  return n
end
local function field(x,y,w,h,text,bg,fg,bet,active)
  local staked=totalFor(bet.kind,bet.value)
  -- White outlines and coloured number pockets on green felt, like the reference table.
  rect(x,y,w,h,C.white)
  local ix,iy,iw,ih=x+1,y+1,w-2,h-2
  if iw>0 and ih>0 then
    rect(ix,iy,iw,ih,C.green)
    local pocket=(bet.kind=="number" and bet.value~=0) or bet.kind=="red" or bet.kind=="black"
    local fill=pocket and bg or C.green
    if pocket then
      for dy=0,ih-1 do
        local ny=ih==1 and 0 or (2*dy/(ih-1)-1)
        local half=math.floor((iw/2)*math.sqrt(math.max(0,1-ny*ny)))
        local left=math.max(0,math.floor(iw/2)-half)
        local right=math.min(iw-1,math.floor((iw-1)/2)+half)
        if right>=left then rect(ix+left,iy+dy,right-left+1,1,fill) end
      end
    end
    if #text>iw then
      label(x,y+math.floor((h-1)/2),w,text,C.white,fill)
    elseif not bigLabel(ix,iy,iw,ih,text,C.white,fill) then
      label(ix,iy+math.floor((ih-1)/2),iw,text,C.white,fill)
    end
  else
    rect(x,y,w,h,bg)
    label(x,y+math.floor((h-1)/2),w,text,fg,bg)
  end
  if active then buttons[#buttons+1]={x=x,y=y,w=w,h=h,action="bet",data=bet} end
  if staked>0 then
    mon.setCursorPos(x,y); mon.setBackgroundColor(C.white); mon.setTextColor(C.black); mon.write("*")
  end
end
local function drawBoard()
  local active=screen=="betting"
  local x,y=bx,boardY
  field(x,y,zeroW,rowH*3,"0",C.green,C.white,{kind="number",value=0,label="0"},active)
  for row=1,3 do
    for col=1,12 do
      local n=(col-1)*3+(4-row)
      field(x+zeroW+(col-1)*cellW,y+(row-1)*rowH,cellW,rowH,tostring(n),numberColor(n),C.white,
        {kind="number",value=n,label=tostring(n)},active)
    end
    local n=4-row
    field(x+zeroW+12*cellW,y+(row-1)*rowH,columnW,rowH,"2:1",C.gray,C.white,
      {kind="column",value=n,label="Column "..n},active)
  end
  for d=1,3 do
    field(x+zeroW+(d-1)*4*cellW,dozenY,4*cellW,rowH,({"1ST 12","2ND 12","3RD 12"})[d],C.gray,C.white,
      {kind="dozen",value=d,label="Dozen "..d},active)
  end
  local outside={{"1 TO 18","low",C.gray},{"EVEN","even",C.gray},{"RED","red",C.red},
    {"BLACK","black",C.black},{"ODD","odd",C.gray},{"19 TO 36","high",C.gray}}
  for i,v in ipairs(outside) do
    field(x+zeroW+(i-1)*2*cellW,dozenY+rowH,2*cellW,rowH,v[1],v[3],C.white,
      {kind=v[2],label=v[1]},active)
  end
  rect(x,infoY,boardW,1,C.black)
  local balance=current and ((current.estimated and "~" or "")..tostring(current.balance)) or "-"
  label(x,infoY,boardW,"BALANCE: "..balance.." | CHIP: "..chip.." | BET: "..total,C.yellow,C.black)
  local n=math.floor(boardW/7)
  if screen=="betting" then
    button(x,controlY,n,controlH,"-10",C.gray,C.white,"chip",-10)
    button(x+n,controlY,n,controlH,"-1",C.gray,C.white,"chip",-1)
    button(x+2*n,controlY,n,controlH,"+1",C.gray,C.white,"chip",1)
    button(x+3*n,controlY,n,controlH,"+10",C.gray,C.white,"chip",10)
    button(x+4*n,controlY,n+1,controlH,"UNDO",C.orange,C.black,"undo")
    button(x+5*n+1,controlY,boardW-5*n-1,controlH,"CONFIRM",C.lime,C.black,"submit")
  end
  rect(x,statusY,boardW,2,C.black)
  label(x,statusY,boardW,status,C.white,C.black)
  if result~=nil and screen~="spinning" then
    local col=result==0 and "GREEN" or (red[result] and "RED" or "BLACK")
    label(x,statusY+1,boardW,"RESULT: "..result.." "..col,C.yellow,C.black)
  end
end
local function drawTable()
  buttons={}
  mon.setBackgroundColor(C.green); mon.clear()
  local title=mode=="multi" and "MULTIPLAYER" or (mode=="single" and "SINGLE PLAYER" or "WELCOME")
  local sub=screen=="betting" and ("Account "..(current and current.account or "-")) or (#sessions.." players signed in")
  header(title.." | "..sub.." | Bank "..CONFIG.bankServer)
  drawWheel(rotation,ballAngle,0.73)
  local y=H-6
  if y+2<=H then
    rect(1,y,wheelW,math.min(H-y+1,7),C.black)
    label(1,y,wheelW,"PLAYERS: "..#sessions,C.yellow,C.black)
    if screen=="results" then
      for i,p in ipairs(players) do
        if y+i<=H then label(1,y+i,wheelW,"Player "..i..": +"..p.payout,C.white,C.black) end
      end
    else
      label(1,y+1,wheelW,"Tap a field to place a chip",C.white,C.black)
      label(1,y+2,wheelW,"Multiple bets are allowed",C.white,C.black)
      for i=0,2 do
        local b=bets[#bets-i]
        if b and y+3+i<=H then
          label(1,y+3+i,wheelW,b.label.." +"..b.amount,C.yellow,C.black)
        end
      end
    end
  end
  drawBoard()
end
local function nextSession()
  for _,s in ipairs(sessions) do if not s.roundBet then return s end end
  return nil
end
local function uRect(x,y,w,h,bg)
  control.setBackgroundColor(bg)
  for yy=y,y+h-1 do control.setCursorPos(x,yy); control.write(string.rep(" ",w)) end
end
local function uLabel(x,y,w,text,fg,bg)
  text=tostring(text):sub(1,w)
  control.setBackgroundColor(bg); control.setTextColor(fg)
  control.setCursorPos(x+math.floor((w-#text)/2),y); control.write(text)
end
local function uButton(x,y,w,h,text,bg,fg,action,data)
  uRect(x,y,w,h,bg); uLabel(x,y+math.floor((h-1)/2),w,text,fg,bg)
  if action then uiButtons[#uiButtons+1]={x=x,y=y,w=w,h=h,action=action,data=data} end
end
local function drawControl()
  uiButtons={}; control.setBackgroundColor(C.green); control.clear()
  uRect(1,1,CW,1,C.black); uLabel(1,1,CW,"ROULETTE - PLAYER CONTROL",C.yellow,C.black)
  local gap=CH>=18 and 1 or 0
  local actionH=CH>=15 and 2 or 1
  if screen=="menu" then
    uLabel(1,2,CW,"SELECT GAME MODE",C.white,C.green)
    local w=math.floor((CW-5)/2)
    local h=math.max(2,math.floor(CH/4))
    uButton(2,4,w,h,"SINGLE",C.gray,C.white,"mode","single")
    uButton(CW-w,4,w,h,CW<25 and "MULTI" or "MULTIPLAYER",C.red,C.white,"mode","multi")
  elseif screen=="waiting" then
    uLabel(1,math.floor(CH/2)-1,CW,"INSERT YOUR BANK CARD",C.yellow,C.green)
    uLabel(1,math.floor(CH/2)+1,CW,"The card will be ejected",C.white,C.green)
    uButton(2,CH-2-actionH,CW-2,actionH,"CANCEL",C.red,C.white,"cancel_card")
  elseif screen=="pin" then
    uLabel(1,2,CW,"PIN: "..string.rep("*",#input),C.yellow,C.green)
    local kw=math.floor((CW-2)/3)
    local kh=math.max(1,math.floor((CH-4-4*gap)/5))
    local y0=3
    for row=1,3 do for col=1,3 do
      local n=(row-1)*3+col
      uButton(2+(col-1)*kw,y0+(row-1)*(kh+gap),kw-1,kh,tostring(n),C.gray,C.white,"digit",tostring(n))
    end end
    local y=y0+3*(kh+gap)
    uButton(2,y,kw-1,kh,"DEL",C.orange,C.black,"backspace")
    uButton(2+kw,y,kw-1,kh,"0",C.gray,C.white,"digit","0")
    uButton(2+2*kw,y,kw-1,kh,"OK",C.lime,C.black,"confirm")
    uButton(2,y+kh+gap,CW-2,kh,"CANCEL",C.red,C.white,"cancel")
  elseif screen=="lobby" or screen=="results" then
    local rh=math.max(1,math.floor((CH-6-3*gap)/4))
    local left=math.floor(CW*0.46)
    local middle=math.floor((CW-left)/2)
    local right=CW-left-middle
    local nextPlayer=nextSession()
    for i,s in ipairs(sessions) do
      local y=3+(i-1)*(rh+gap)
      local bal=(s.estimated and "~" or "")..tostring(s.balance)
      uRect(1,y,left,rh,C.black)
      uLabel(1,y,left,"P"..i.." $"..bal,C.yellow,C.black)
      if rh>=2 then uLabel(1,y+rh-1,left,"ID "..s.account,C.white,C.black) end
      if screen=="results" then
        uButton(left+1,y,middle,rh,s.decided and "STAYING" or "STAY",C.lime,C.black,not s.decided and "stay" or nil,s)
        uButton(left+middle+1,y,right,rh,"LEAVE",C.red,C.white,"leave",s)
      else
        local title=s.roundBet and "READY" or (s==nextPlayer and "PLAY" or "WAIT")
        uButton(left+1,y,middle,rh,title,C.lime,C.black,s==nextPlayer and "select" or nil,s)
        uButton(left+middle+1,y,right,rh,"LEAVE",C.red,C.white,"leave",s)
      end
    end
    if screen=="lobby" then
      local w=math.floor(CW/2)
      local y=3+4*rh+3*gap
      if mode=="multi" and #sessions<CONFIG.maxPlayers then uButton(1,y,w,actionH,CW<25 and "ADD" or "ADD CARD",C.gray,C.white,"join") end
      if #players>0 and not nextPlayer then uButton(w+1,y,CW-w,actionH,"SPIN",C.lime,C.black,"spin") end
    end
  elseif screen=="betting" then
    uLabel(1,3,CW,"ACCOUNT "..(current and current.account or "-"),C.yellow,C.green)
    uLabel(1,4,CW,"BALANCE: "..(current and current.balance or "-"),C.white,C.green)
    uLabel(1,5,CW,"PLACE BETS ON THE TABLE",C.white,C.green)
    uButton(2,CH-2-actionH,CW-2,actionH,CW<25 and "BACK" or "BACK TO PLAYERS",C.gray,C.white,"lobby")
  else
    uLabel(1,math.floor(CH/2),CW,screen=="spinning" and "WHEEL SPINNING" or "GAME PAUSED",C.yellow,C.green)
  end
  uRect(1,CH,CW,1,C.black); uLabel(1,CH,CW,status,C.white,C.black)
end
local function draw()
  drawTable()
  drawControl()
end

-- Anhaengen statt Ueberschreiben: fruehere Transaktionsstaende bleiben erhalten.
local function journal(phase)
  local f=assert(fs.open(CONFIG.journal,"a"),"Could not write transaction journal")
  f.writeLine("--- "..phase.." ---")
  if result~=nil then f.writeLine("Result: "..result) end
  for i,p in ipairs(players) do
    f.writeLine("Player "..i.."; Account "..p.account.."; Bet "..p.total.."; Status "..p.stage.."; Payout "..(p.payout or "pending"))
    local totals,order={},{}
    for _,b in ipairs(p.bets) do
      local key=b.kind..":"..tostring(b.value)
      if not totals[key] then totals[key]={label=b.label,amount=0}; order[#order+1]=key end
      totals[key].amount=totals[key].amount+b.amount
    end
    for _,key in ipairs(order) do f.writeLine("  "..totals[key].label..": "..totals[key].amount) end
  end
  f.close()
end
local function clearJournal() if fs.exists(CONFIG.journal) then fs.delete(CONFIG.journal) end end
local function halt(message)
  status=message.." - CHECK JOURNAL"
  screen="blocked"; draw()
  error(message..". Check the bank and "..CONFIG.journal.." manually; see README.md.",0)
end
local function bank(command,acct,amount,pin)
  local msg=command=="bal" and {"bal",acct,CONFIG.atm,pin} or {command,acct,amount,CONFIG.atm,pin}
  rednet.send(CONFIG.bankServer,msg,"banking")
  local deadline=os.clock()+CONFIG.bankTimeout
  while true do
    local remaining=deadline-os.clock()
    if remaining<=0 then return nil,"Timeout" end
    local sender,res=rednet.receive("banking",remaining)
    if not sender then return nil,"Timeout" end
    if sender==CONFIG.bankServer and type(res)=="table" and res[1]==command.."R" then
      if res[2]==true then return true,res[3] end
      if res[2]==false then return false,res[3] end
      return nil,"Unexpected bank response"
    end
  end
end
local function login(pin)
  status="Checking account with bank..."; draw()
  local ok,res=bank("bal",account,nil,pin)
  if ok~=true or not tonumber(res) then
    account=nil; screen="waiting"; status="Login failed: "..tostring(res)..". Insert card again."; return
  end
  local session={account=account,pin=pin,balance=tonumber(res),estimated=false,roundBet=false}
  sessions[#sessions+1]=session
  current=nil; account=nil; bets={}; total=0; screen="lobby"; status="Signed in. Players bet in login order."
end
local function submitPlayer()
  if not current then screen="lobby"; status="Please sign in first."; return end
  status="Checking balance..."; draw()
  local ok,res=bank("bal",current.account,nil,current.pin)
  if ok~=true or not tonumber(res) then screen="betting"; status="Balance unavailable: "..tostring(res); return end
  current.balance=tonumber(res); current.estimated=false
  if current.balance<total then screen="betting"; status="Insufficient balance"; return end
  local p={account=current.account,pin=current.pin,bets=bets,total=total,stage="WITHDRAWAL_UNCERTAIN",session=current}
  players[#players+1]=p
  journal("WITHDRAWAL PREPARED OR SENT")
  ok,res=bank("wit",current.account,total,current.pin)
  if ok==nil then halt("Withdrawal not confirmed") end
  if not ok then
    p.stage="REJECTED"; journal("WITHDRAWAL REJECTED")
    table.remove(players)
    if #players==0 then clearJournal() end
    screen="betting"; status="Bet rejected: "..tostring(res); return
  end
  p.stage="WITHDRAWN"; journal("WITHDRAWAL CONFIRMED")
  current.balance=current.balance-total; current.roundBet=true
  current=nil; bets={}; total=0
  screen="lobby"; status="Bet accepted. Next player, or spin."
end
local function spin()
  if #players==0 or nextSession() then status="Each signed-in player must bet or leave first."; return end
  local index=math.random(1,37)
  result=wheel[index]
  for _,p in ipairs(players) do
    p.payout=0
    for _,bet in ipairs(p.bets) do local yes,mult=wins(bet,result); if yes then p.payout=p.payout+bet.amount*mult end end
    p.stage="RESULT_SET"
  end
  journal("RESULT SET; PAYOUTS NOT YET SENT")
  screen="spinning"; status="No more bets!"; draw(); sound("bass",0.8,5)
  for frame=1,90 do
    local t=frame/90
    rotation=frame*0.16
    local a=-frame*(0.6-0.35*t)
    if frame>72 then
      local target=rotation+(index-1)*TWO_PI/37
      a=a+((target-a+math.pi)%TWO_PI-math.pi)*(frame-72)/18
    end
    drawWheel(rotation,a,0.83-0.10*t)
    if frame%3==0 then sound("hat",0.35,math.floor(10+8*t)) end
    sleep(0.05+0.09*t*t)
  end
  ballAngle=rotation+(index-1)*TWO_PI/37
  for i,p in ipairs(players) do
    if p.payout>0 then
      p.stage="PAYOUT_UNCERTAIN"; journal("PAYOUT PREPARED OR SENT")
      status="Paying player "..i.." ..."; draw()
      local ok,res=bank("dep",p.account,p.payout,p.pin)
      if ok~=true then halt("Payout for player "..i.." not confirmed: "..tostring(res)) end
      p.stage="PAID"; journal("PAYOUT CONFIRMED")
      p.session.balance=p.session.balance+p.payout
    else
      p.stage="LOST"; journal("PLAYER LOST")
    end
    p.pin=nil
  end
  clearJournal()
  for _,s in ipairs(sessions) do
    s.lastPayout=0
    for _,p in ipairs(players) do if p.session==s then s.lastPayout=p.payout end end
    s.roundBet=false; s.decided=false
    local ok,res=bank("bal",s.account,nil,s.pin)
    if ok==true and tonumber(res) then s.balance=tonumber(res); s.estimated=false
    else s.estimated=true end
  end
  screen="results"; status="Each player chooses STAY or LEAVE."
  sound("bell",1,14)
end
local function reset()
  for _,s in ipairs(sessions) do s.pin=nil end
  players={}; sessions={}; current=nil; bets={}; total=0; chip=CONFIG.minChip; mode=nil; screen="menu"
  status="Choose a game mode"; input=""; account=nil; result=nil; rotation=0; ballAngle=nil
end
local function cardInserted(side)
  if screen~="waiting" or peripheral.getType(side)~="drive" then return end
  local ok,id=pcall(disk.getID,side)
  local ejectOK=pcall(disk.eject,side)
  if not ejectOK then status="Could not eject card."; return end
  if not ok or type(id)~="number" then status="Invalid bank card. Insert another card."; return end
  for _,s in ipairs(sessions) do
    if s.account==id then status="This account is already signed in."; return end
  end
  account=id; input=""; screen="pin"; status="Enter your five-digit PIN."
end
local function waitForCard()
  screen="waiting"; account=nil; input=""
  status="Insert bank card."
  local found=false
  for _,side in ipairs(peripheral.getNames()) do
    if peripheral.getType(side)=="drive" then
      found=true
      local ok,present=pcall(disk.isPresent,side)
      if ok and present then cardInserted(side); return end
    end
  end
  if not found then status="No disk drive found. Connect a drive." end
end
local function decisionsDone()
  for _,s in ipairs(sessions) do if not s.decided then return false end end
  return true
end
local function finishDecisions()
  if #sessions==0 then reset(); return end
  if decisionsDone() then
    players={}; bets={}; total=0; current=nil; screen="lobby"
    status="Next round: select the next player or add a card."
  end
end
math.randomseed((os.epoch and os.epoch("utc") or math.floor(os.clock()*1000))%2147483647)
draw()
while true do
  local event,side,x,y=os.pullEvent()
  if event=="disk" and screen=="waiting" then
    cardInserted(side); draw()
  elseif event=="monitor_touch" and (side==CONFIG.monitor or side==controlName) then
    local activeButtons=side==CONFIG.monitor and buttons or uiButtons
    for _,b in ipairs(activeButtons) do
      if x>=b.x and x<b.x+b.w and y>=b.y and y<b.y+b.h then
        sound("hat",0.4,15)
        local a,d=b.action,b.data
        if a=="mode" then mode=d; waitForCard()
        elseif a=="bet" then
          if total+chip<=CONFIG.maxTotal then
            bets[#bets+1]={kind=d.kind,value=d.value,label=d.label,amount=chip}; total=total+chip
            status="Bet: "..d.label.." +"..chip
          else status="Maximum total bet: "..CONFIG.maxTotal end
        elseif a=="chip" then chip=math.max(CONFIG.minChip,math.min(CONFIG.maxTotal,chip+d))
        elseif a=="undo" then
          local last=table.remove(bets)
          if last then total=total-last.amount; status="Last chip removed" else status="No chips to remove" end
        elseif a=="submit" then
          if total==0 then status="Place at least one chip first"
          else submitPlayer() end
        elseif a=="digit" then
          if #input<5 then input=input..d end
        elseif a=="backspace" then input=input:sub(1,-2)
        elseif a=="cancel" or a=="cancel_card" then
          input=""; account=nil
          if #sessions==0 then reset() else screen="lobby"; status="Login cancelled." end
        elseif a=="confirm" and screen=="pin" then
          if #input~=5 then status="PIN must contain 5 digits"
          else local pin=input; input=""; login(pin); pin=nil end
        elseif a=="join" then waitForCard()
        elseif a=="select" then
          if d==nextSession() then
            current=d; bets={}; total=0; screen="betting"
            local ok,res=bank("bal",d.account,nil,d.pin)
            if ok==true and tonumber(res) then d.balance=tonumber(res); d.estimated=false; status="Tap fields on the table to place chips."
            else d.estimated=true; status="Balance could not be refreshed." end
          end
        elseif a=="lobby" then current=nil; bets={}; total=0; screen="lobby"; status="Unconfirmed chips removed."
        elseif a=="stay" then d.decided=true; status="Player stays signed in."; finishDecisions()
        elseif a=="leave" then
          if d.roundBet and screen=="lobby" then status="Bet already placed; finish the round first."
          else
            d.pin=nil
            for i,s in ipairs(sessions) do if s==d then table.remove(sessions,i); break end end
            if screen=="results" then finishDecisions()
            elseif #sessions==0 then reset()
            else status="Player signed out; others can continue." end
          end
        elseif a=="spin" then spin()
        end
        draw(); break
      end
    end
  end
end
