-- Roulette fuer CC: Tweaked und BlackjackMP-Banking. Siehe README.md.
local CONFIG = {
  bankServer = 6829,
  atm = "casino_1", -- Muss mit der ATM-Kennung des Banking-Servers uebereinstimmen.
  monitor = "top",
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
  error("Advanced Monitor fehlt an " .. CONFIG.monitor, 0)
end
if not mon.isColor() then error("Bitte einen Advanced Monitor verwenden.", 0) end
if peripheral.getType(CONFIG.modem) ~= "modem" then
  error("Modem fehlt an " .. CONFIG.modem, 0)
end
mon.setTextScale(0.5)
local W,H = mon.getSize()
if W < 90 or H < 28 then
  error("Monitor zu klein: mindestens 90 x 28 Zeichen bei 0.5, vorhanden: " .. W .. " x " .. H, 0)
end
if fs.exists(CONFIG.journal) then
  error("Offener Bankvorgang in " .. CONFIG.journal .. ". Erst manuell klaeren; siehe README.md.", 0)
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

local wheelW=math.min(48,math.max(30,math.floor(W*0.34)))
local cellW=math.min(7,math.floor((W-wheelW-8)/12))
local boardW=cellW*12+7
local bx=wheelW+2
local rowH=H>=35 and 3 or 2
local boardY=4
local dozenY=boardY+rowH*3
local infoY=dozenY+4
local wheelRX=math.floor((wheelW-4)/2)
local wheelRY=math.min(9,math.floor((H-9)/2))
local wheelCX=math.floor((wheelW+1)/2)
local wheelCY=wheelRY+3
local TWO_PI=2*math.pi
local hex="0123456789abcdef"
local buttons={}
local players={}
local bets={}
local total=0
local chip=CONFIG.minChip
local mode=nil
local screen="menu"
local status="Spielmodus waehlen"
local input=""
local account=nil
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
local function button(x,y,w,h,s,bg,fg,action,data)
  rect(x,y,w,h,bg)
  label(x,y+math.floor((h-1)/2),w,s,fg,bg)
  if action then buttons[#buttons+1]={x=x,y=y,w=w,h=h,action=action,data=data} end
end
local function angle(y,x)
  if x>0 then return math.atan(y/x) end
  if x<0 and y>=0 then return math.atan(y/x)+math.pi end
  if x<0 then return math.atan(y/x)-math.pi end
  return y>=0 and math.pi/2 or -math.pi/2
end
local function digit(c)
  local i=0
  while c>1 do c=c/2; i=i+1 end
  return hex:sub(i+1,i+1)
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
  label(1,1,W,"R O U L E T T E   |   EUROPAEISCH   |   0 - 36",C.yellow,C.black)
  label(1,2,W,s,C.white,C.black)
end
local function totalFor(kind,value)
  local n=0
  for _,b in ipairs(bets) do if b.kind==kind and b.value==value then n=n+b.amount end end
  return n
end
local function field(x,y,w,h,text,bg,fg,bet,active)
  local staked=totalFor(bet.kind,bet.value)
  if staked>0 then text=text.."*" end
  button(x,y,w,h,text,bg,fg,active and "bet" or nil,bet)
end
local function drawBoard()
  local active=screen=="betting"
  local x,y=bx,boardY
  field(x,y,3,rowH*3,"0",C.lime,C.black,{kind="number",value=0,label="0"},active)
  for row=1,3 do
    for col=1,12 do
      local n=(col-1)*3+(4-row)
      field(x+3+(col-1)*cellW,y+(row-1)*rowH,cellW,rowH,tostring(n),numberColor(n),C.white,
        {kind="number",value=n,label=tostring(n)},active)
    end
    local n=4-row
    field(x+3+12*cellW,y+(row-1)*rowH,4,rowH,"2:1",C.gray,C.white,
      {kind="column",value=n,label="Kolonne "..n},active)
  end
  for d=1,3 do
    field(x+3+(d-1)*4*cellW,dozenY,4*cellW,2,({"1-12","13-24","25-36"})[d],C.gray,C.white,
      {kind="dozen",value=d,label="Dutzend "..d},active)
  end
  local outside={{"1-18","low",C.gray},{"GERADE","even",C.gray},{"ROT","red",C.red},
    {"SCHWARZ","black",C.black},{"UNGERADE","odd",C.gray},{"19-36","high",C.gray}}
  for i,v in ipairs(outside) do
    field(x+3+(i-1)*2*cellW,dozenY+2,2*cellW,2,v[1],v[3],C.white,
      {kind=v[2],label=v[1]},active)
  end
  rect(x,infoY,boardW,1,C.black)
  label(x,infoY,boardW,"CHIP: "..chip.."  |  EINSATZ: "..total.."  |  * = BESETZT",C.yellow,C.black)
  local n=math.floor(boardW/7)
  if screen=="betting" then
    button(x,infoY+1,n,2,"-10",C.gray,C.white,"chip",-10)
    button(x+n,infoY+1,n,2,"-1",C.gray,C.white,"chip",-1)
    button(x+2*n,infoY+1,n,2,"+1",C.gray,C.white,"chip",1)
    button(x+3*n,infoY+1,n,2,"+10",C.gray,C.white,"chip",10)
    button(x+4*n,infoY+1,n+1,2,"ZURUECK",C.orange,C.black,"undo")
    button(x+5*n+1,infoY+1,boardW-5*n-1,2,"WEITER",C.lime,C.black,"submit")
  elseif screen=="lobby" then
    if mode=="multi" and #players<CONFIG.maxPlayers then
      button(x,infoY+1,math.floor(boardW/2)-1,2,"NAECHSTER SPIELER",C.gray,C.white,"next")
    end
    button(x+math.floor(boardW/2),infoY+1,boardW-math.floor(boardW/2),2,"DREHEN",C.lime,C.black,"spin")
  elseif screen=="results" then
    button(x,infoY+1,boardW,2,"NEUE RUNDE",C.lime,C.black,"restart")
  end
  rect(x,infoY+3,boardW,2,C.black)
  label(x,infoY+3,boardW,status,C.white,C.black)
  if result~=nil and screen~="spinning" then
    local col=result==0 and "GRUEN" or (red[result] and "ROT" or "SCHWARZ")
    label(x,infoY+4,boardW,"ERGEBNIS: "..result.." "..col,C.yellow,C.black)
  end
  if screen=="betting" and mode=="multi" and #players>0 then
    button(x,infoY+5,boardW,2,"ZUR SPIELER-AUSWAHL",C.gray,C.white,"lobby")
  end
end
local function drawTable()
  buttons={}
  mon.setBackgroundColor(C.green); mon.clear()
  local title=mode=="multi" and "MEHRSPIELER" or "EINZELSPIELER"
  local sub=screen=="betting" and ("Spieler "..(#players+1)) or (#players.." Spieler bereit")
  header(title.." | "..sub.." | Bank "..CONFIG.bankServer)
  drawWheel(rotation,ballAngle,0.73)
  local y=wheelCY+wheelRY+1
  if y+2<=H then
    rect(1,y,wheelW,math.min(H-y+1,7),C.black)
    label(1,y,wheelW,"SPIELER BEREIT: "..#players,C.yellow,C.black)
    if screen=="results" then
      for i,p in ipairs(players) do
        if y+i<=H then label(1,y+i,wheelW,"Spieler "..i..": +"..p.payout,C.white,C.black) end
      end
    else
      label(1,y+1,wheelW,"Feld tippen = Chip setzen",C.white,C.black)
      label(1,y+2,wheelW,"Mehrere Felder moeglich",C.white,C.black)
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
local function drawMenu()
  buttons={}; mon.setBackgroundColor(C.green); mon.clear(); header("BITTE SPIELMODUS WAEHLEN")
  local width=math.min(42,math.floor((W-12)/2))
  local x=math.floor((W-(width*2+4))/2)+1
  local y=math.floor(H/2)-2
  button(x,y,width,4,"ALLEINE",C.gray,C.white,"mode","single")
  button(x+width+4,y,width,4,"MEHRERE SPIELER",C.red,C.white,"mode","multi")
  label(1,y+6,W,"Bis zu "..CONFIG.maxPlayers.." Spieler setzen nacheinander auf dieselbe Kugel.",C.white,C.green)
end
local function drawPad()
  buttons={}; mon.setBackgroundColor(C.green); mon.clear()
  local isPin=screen=="pin"
  header(isPin and "PIN AUF DEM MONITOR EINGEBEN" or "KONTO-ID AUF DEM MONITOR EINGEBEN")
  local w=math.min(39,W-4); local x=math.floor((W-w)/2)+1
  local shown=isPin and string.rep("*",#input) or input
  rect(x,4,w,3,C.black)
  label(x,5,w,(isPin and "PIN: " or "KONTO-ID: ")..shown,C.yellow,C.black)
  local kw=math.floor(w/3)
  for row=1,3 do for col=1,3 do
    local n=(row-1)*3+col
    button(x+(col-1)*kw,7+(row-1)*3,kw-1,2,tostring(n),C.gray,C.white,"digit",tostring(n))
  end end
  button(x,16,kw-1,2,"<",C.orange,C.black,"backspace")
  button(x+kw,16,kw-1,2,"0",C.gray,C.white,"digit","0")
  button(x+2*kw,16,kw-1,2,"OK",C.lime,C.black,"confirm")
  button(x,19,w-1,2,"ABBRECHEN",C.red,C.white,"cancel")
  label(1,22,W,status,C.white,C.green)
end
local function draw()
  if screen=="menu" then drawMenu()
  elseif screen=="account" or screen=="pin" then drawPad()
  else drawTable() end
end

-- Anhaengen statt Ueberschreiben: fruehere Transaktionsstaende bleiben erhalten.
local function journal(phase)
  local f=assert(fs.open(CONFIG.journal,"a"),"Bankjournal konnte nicht geschrieben werden")
  f.writeLine("--- "..phase.." ---")
  if result~=nil then f.writeLine("Ergebnis: "..result) end
  for i,p in ipairs(players) do
    f.writeLine("Spieler "..i.."; Konto "..p.account.."; Einsatz "..p.total.."; Status "..p.stage.."; Auszahlung "..(p.payout or "offen"))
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
  status=message.." - JOURNAL PRUEFEN"
  screen="blocked"; draw()
  error(message..". Bank und "..CONFIG.journal.." manuell pruefen; siehe README.md.",0)
end
local function bank(command,acct,amount,pin)
  local msg=command=="bal" and {"bal",acct,CONFIG.atm,pin} or {command,acct,amount,CONFIG.atm,pin}
  rednet.send(CONFIG.bankServer,msg,"banking")
  local deadline=os.clock()+CONFIG.bankTimeout
  while true do
    local remaining=deadline-os.clock()
    if remaining<=0 then return nil,"Zeitueberschreitung" end
    local sender,res=rednet.receive("banking",remaining)
    if not sender then return nil,"Zeitueberschreitung" end
    if sender==CONFIG.bankServer and type(res)=="table" and res[1]==command.."R" then
      if res[2]==true then return true,res[3] end
      if res[2]==false then return false,res[3] end
      return nil,"Unbekannte Bankantwort"
    end
  end
end
local function submitPlayer(pin)
  status="Bank prueft Spieler "..(#players+1).." ..."; draw()
  local ok,res=bank("bal",account,nil,pin)
  if ok~=true then screen="betting"; status="Bank-Anmeldung fehlgeschlagen: "..tostring(res); return end
  if not tonumber(res) or tonumber(res)<total then screen="betting"; status="Nicht genug Guthaben"; return end
  local p={account=account,pin=pin,bets=bets,total=total,stage="ABBUCHUNG_UNKLAR"}
  players[#players+1]=p
  journal("ABBUCHUNG VORBEREITET ODER GESENDET")
  ok,res=bank("wit",account,total,pin)
  if ok==nil then halt("Abbuchung nicht bestaetigt") end
  if not ok then
    p.stage="ABGELEHNT"; journal("ABBUCHUNG ABGELEHNT")
    table.remove(players)
    if #players==0 then clearJournal() end
    screen="betting"; status="Einsatz abgelehnt: "..tostring(res); return
  end
  p.stage="ABGEBUCHT"; journal("EINSATZ BESTAETIGT")
  account=nil; bets={}; total=0
  screen="lobby"; status="Einsatz gebucht. "..(mode=="single" and "Drehen starten." or "Naechster Spieler oder drehen.")
end
local function spin()
  if #players==0 then status="Noch kein Spieler bereit"; return end
  local index=math.random(1,37)
  result=wheel[index]
  for _,p in ipairs(players) do
    p.payout=0
    for _,bet in ipairs(p.bets) do local yes,mult=wins(bet,result); if yes then p.payout=p.payout+bet.amount*mult end end
    p.stage="ERGEBNIS_FESTGELEGT"
  end
  journal("ERGEBNIS FESTGELEGT; AUSZAHLUNGEN NOCH NICHT GESENDET")
  screen="spinning"; status="Keine weiteren Einsaetze!"; draw(); sound("bass",0.8,5)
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
      p.stage="AUSZAHLUNG_UNKLAR"; journal("AUSZAHLUNG VORBEREITET ODER GESENDET")
      status="Auszahlung fuer Spieler "..i.." ..."; draw()
      local ok,res=bank("dep",p.account,p.payout,p.pin)
      if ok~=true then halt("Auszahlung Spieler "..i.." nicht bestaetigt: "..tostring(res)) end
      p.stage="AUSGEZAHLT"; journal("AUSZAHLUNG BESTAETIGT")
    else
      p.stage="VERLOREN"; journal("SPIELER VERLOREN")
    end
    p.pin=nil
  end
  clearJournal()
  screen="results"; status="Runde abgeschlossen. Auszahlungen links."
  sound("bell",1,14)
end
local function reset()
  players={}; bets={}; total=0; chip=CONFIG.minChip; mode=nil; screen="menu"
  status="Spielmodus waehlen"; input=""; account=nil; result=nil; rotation=0; ballAngle=nil
end
math.randomseed((os.epoch and os.epoch("utc") or math.floor(os.clock()*1000))%2147483647)
draw()
while true do
  local _,side,x,y=os.pullEvent("monitor_touch")
  if side==CONFIG.monitor then
    for _,b in ipairs(buttons) do
      if x>=b.x and x<b.x+b.w and y>=b.y and y<b.y+b.h then
        sound("hat",0.4,15)
        local a,d=b.action,b.data
        if a=="mode" then mode=d; screen="betting"; status="Felder antippen und Chips setzen"
        elseif a=="bet" then
          if total+chip<=CONFIG.maxTotal then
            bets[#bets+1]={kind=d.kind,value=d.value,label=d.label,amount=chip}; total=total+chip
            status="Gesetzt: "..d.label.." +"..chip
          else status="Maximaler Gesamteinsatz: "..CONFIG.maxTotal end
        elseif a=="chip" then chip=math.max(CONFIG.minChip,math.min(CONFIG.maxTotal,chip+d))
        elseif a=="undo" then
          local last=table.remove(bets)
          if last then total=total-last.amount; status="Letzter Chip entfernt" else status="Kein Chip vorhanden" end
        elseif a=="submit" then
          if total==0 then status="Bitte zuerst mindestens ein Feld setzen"
          else screen="account"; input=""; status="Konto-ID der Bankkarte eingeben" end
        elseif a=="digit" then
          if #input<(screen=="pin" and 5 or 12) then input=input..d end
        elseif a=="backspace" then input=input:sub(1,-2)
        elseif a=="cancel" then screen="betting"; input=""; account=nil; status="Anmeldung abgebrochen"
        elseif a=="confirm" and screen=="account" then
          if input=="" then status="Bitte Konto-ID eingeben"
          else account=tonumber(input); input=""; screen="pin"; status="Fuenfstellige PIN eingeben" end
        elseif a=="confirm" and screen=="pin" then
          if #input~=5 then status="Die PIN muss 5 Ziffern haben"
          else local pin=input; input=""; submitPlayer(pin); pin=nil end
        elseif a=="next" then screen="betting"; status="Spieler "..(#players+1)..": Felder waehlen"
        elseif a=="lobby" then bets={}; total=0; screen="lobby"; status="Offene Chips entfernt. Drehen oder naechster Spieler."
        elseif a=="spin" then spin()
        elseif a=="restart" then reset() end
        draw(); break
      end
    end
  end
end
