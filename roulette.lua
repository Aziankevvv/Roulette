-- Europaeisches Roulette fuer CC: Tweaked / BlackjackMP-Banking.
-- Einstellungen vor dem ersten Start pruefen. Siehe README.md.
local CONFIG = {
  bankServer = 6829,
  atm = "casino_1",
  monitor = "top",
  modem = "back",
  speaker = nil, -- nil: ersten angeschlossenen Speaker automatisch finden
  minBet = 1,
  maxBet = 1000,
  bankTimeout = 8,
  journal = "roulette_offen.txt",
}

local C = colors
local mon = peripheral.wrap(CONFIG.monitor)
if not mon or peripheral.getType(CONFIG.monitor) ~= "monitor" then
  error("Ein Advanced Monitor muss an '" .. CONFIG.monitor .. "' angeschlossen sein.", 0)
end
if not mon.isColor() then error("Bitte einen Advanced Monitor verwenden.", 0) end
if peripheral.getType(CONFIG.modem) ~= "modem" then
  error("Kein Modem an '" .. CONFIG.modem .. "'. CONFIG.modem anpassen.", 0)
end
mon.setTextScale(0.5)
local W, H = mon.getSize()
if W < 56 or H < 28 then
  error("Monitor zu klein: mindestens 56 x 28 Zeichen bei Textskalierung 0.5; vorhanden: " .. W .. " x " .. H, 0)
end
rednet.open(CONFIG.modem)
local speaker = CONFIG.speaker and peripheral.wrap(CONFIG.speaker) or peripheral.find("speaker")
local function sound(instrument, volume, pitch)
  if speaker then pcall(speaker.playNote, instrument, volume, pitch) end
end

local wheel = {0,32,15,19,4,21,2,25,17,34,6,27,13,36,11,30,8,23,10,5,24,16,33,1,20,14,31,9,22,18,29,7,28,12,35,3,26}
local red = {}
for _, n in ipairs({1,3,5,7,9,12,14,16,18,19,21,23,25,27,30,32,34,36}) do red[n] = true end
local function numberColor(n)
  if n == 0 then return C.green end
  return red[n] and C.red or C.black
end

local selected, amount, result = nil, CONFIG.minBet, nil
local status = "Feld und Einsatz waehlen"
local restingRotation, restingBall = 0, nil
local buttons = {}
-- Den vorhandenen Platz nutzen; alle Zahlen bleiben gleichzeitig sichtbar.
local cellW = math.min(7, math.floor((W - 7) / 12))
local boardW = cellW * 12 + 7
local bx = math.floor((W - boardW) / 2) + 1
local rowH = H >= 35 and 3 or 2
local wheelRY = math.min(9, math.floor((H - (rowH * 3 + 9) - 4) / 2))
local wheelRX = math.min(30, math.floor((boardW - 2) / 2))
local wheelCX, wheelCY = bx + math.floor(boardW / 2), 2 + wheelRY
local boardY = wheelCY + wheelRY + 2
local function rect(x,y,w,h,bg)
  mon.setBackgroundColor(bg)
  for yy = y,y+h-1 do mon.setCursorPos(x,yy); mon.write(string.rep(" ", w)) end
end
local function label(x,y,w,text,fg,bg)
  text = tostring(text):sub(1,w)
  mon.setCursorPos(x + math.floor((w-#text)/2), y)
  mon.setTextColor(fg); mon.setBackgroundColor(bg); mon.write(text)
end
local function button(x,y,w,h,text,bg,fg,bet)
  rect(x,y,w,h,bg)
  label(x,y+math.floor((h-1)/2),w,text,fg,bg)
  if bet then
    buttons[#buttons+1] = {x=x,y=y,w=w,h=h,bet=bet}
    if selected and selected.kind == bet.kind and selected.value == bet.value then
      mon.setCursorPos(x,y); mon.setTextColor(C.yellow); mon.setBackgroundColor(bg); mon.write("*")
    end
  end
end

local function angle(y,x)
  if x > 0 then return math.atan(y/x) end
  if x < 0 and y >= 0 then return math.atan(y/x) + math.pi end
  if x < 0 then return math.atan(y/x) - math.pi end
  if y >= 0 then return math.pi/2 end
  return -math.pi/2
end
local TWO_PI = 2*math.pi
local hex = "0123456789abcdef"
local function colorDigit(c)
  local index = 0
  while c > 1 do c = c / 2; index = index + 1 end
  return hex:sub(index + 1, index + 1)
end
local function drawWheel(rotation, ballAngle, ballRadius)
  local cx, cy, rx, ry = wheelCX, wheelCY, wheelRX, wheelRY
  local ballX, ballY
  if ballAngle then
    ballX = math.floor(math.cos(ballAngle)*rx*ballRadius+0.5)
    ballY = math.floor(math.sin(ballAngle)*ry*ballRadius+0.5)
  end
  local spokes = {}
  for i=0,3 do
    local a = rotation + i*math.pi/2
    local x = math.floor(math.cos(a)*rx*0.39+0.5)
    local y = math.floor(math.sin(a)*ry*0.39+0.5)
    spokes[y .. ":" .. x] = true
  end
  -- Je Zeile nur ein Monitoraufruf: die Animation bleibt auch auf grossen Monitoren fluessig.
  for dy=-ry,ry do
    local chars, foreground, background = {}, {}, {}
    for dx=-rx,rx do
      local r = math.sqrt((dx/rx)^2 + (dy/ry)^2)
      local col, ch, fg = C.green, " ", C.white
      if r <= 1 then
        if r > 0.90 then col = C.brown
        elseif r > 0.62 then
          local a = (angle(dy/ry,dx/rx) - rotation) % TWO_PI
          local index = math.floor(a/TWO_PI*37 + 0.5) % 37 + 1
          col = numberColor(wheel[index])
        elseif r > 0.48 then col = C.orange
        elseif r > 0.18 then col = C.brown
        else col = C.yellow end
      end
      if spokes[dy .. ":" .. dx] then col, ch, fg = C.brown, "+", C.yellow end
      if ballX == dx and ballY == dy then col, ch, fg = C.lightGray, "o", C.white end
      chars[#chars+1], foreground[#foreground+1], background[#background+1] = ch, colorDigit(fg), colorDigit(col)
    end
    mon.setCursorPos(cx-rx,cy+dy)
    mon.blit(table.concat(chars),table.concat(foreground),table.concat(background))
  end
end

local function draw(rotation, ballAngle, ballRadius)
  buttons = {}
  mon.setBackgroundColor(C.green); mon.clear()
  rect(1,1,W,1,C.black)
  label(1,1,W," R O U L E T T E   |   EUROPEAN   |   0 - 36 ",C.yellow,C.black)
  if rotation == nil then rotation, ballAngle, ballRadius = restingRotation, restingBall, 0.73 end
  drawWheel(rotation, ballAngle, ballRadius or 0.82)
  local x, y = bx, boardY
  button(x,y,3,rowH*3,"0",C.lime,C.black,{kind="number",value=0,label="0"})
  for row=1,3 do
    for col=1,12 do
      local n=(col-1)*3+(4-row)
      button(x+3+(col-1)*cellW,y+(row-1)*rowH,cellW,rowH,tostring(n),numberColor(n),C.white,
        {kind="number",value=n,label=tostring(n)})
    end
    button(x+3+12*cellW,y+(row-1)*rowH,4,rowH,"2:1",C.gray,C.white,
      {kind="column",value=4-row,label="Kolonne " .. (4-row)})
  end
  local dozenY = y + rowH*3
  for d=1,3 do
    button(x+3+(d-1)*4*cellW,dozenY,4*cellW,2,({"1-12","13-24","25-36"})[d],C.gray,C.white,
      {kind="dozen",value=d,label="Dutzend " .. d})
  end
  local outside = {
    {"1-18","low",C.gray}, {"GERADE","even",C.gray}, {"ROT","red",C.red},
    {"SCHWARZ","black",C.black}, {"UNGERADE","odd",C.gray}, {"19-36","high",C.gray},
  }
  for i,v in ipairs(outside) do
    button(x+3+(i-1)*2*cellW,dozenY+2,2*cellW,2,v[1],v[3],C.white,{kind=v[2],label=v[1]})
  end
  local betText = selected and selected.label or "kein Feld"
  local infoY = dozenY + 4
  rect(x,infoY,boardW,1,C.black)
  label(x,infoY,boardW,"WAHL: " .. betText .. " | EINSATZ: " .. amount,C.yellow,C.black)
  local controlW = math.floor(boardW / 7)
  button(x,infoY+1,controlW,2,"-10",C.gray,C.white,{kind="amount",value=-10})
  button(x+controlW,infoY+1,controlW,2,"-1",C.gray,C.white,{kind="amount",value=-1})
  button(x+2*controlW,infoY+1,controlW,2,"+1",C.gray,C.white,{kind="amount",value=1})
  button(x+3*controlW,infoY+1,controlW,2,"+10",C.gray,C.white,{kind="amount",value=10})
  button(x+4*controlW+1,infoY+1,boardW-4*controlW-1,2,"DREHEN",C.lime,C.black,{kind="spin"})
  rect(x,infoY+3,boardW,2,C.black)
  label(x,infoY+3,boardW,status,C.white,C.black)
  if result ~= nil then
    local colorName = result == 0 and "GRUEN" or (red[result] and "ROT" or "SCHWARZ")
    label(x,infoY+4,boardW,"LETZTE ZAHL: " .. result .. " " .. colorName,C.yellow,C.black)
  end
end

local function journal(stage, account, bet, stake, extra)
  local f = assert(fs.open(CONFIG.journal, "w"), "Journal konnte nicht geschrieben werden")
  f.writeLine("ROULETTE: OFFENER BANKVORGANG - VOR NEUSTART PRUEFEN")
  f.writeLine("Phase: " .. stage)
  f.writeLine("Konto: " .. tostring(account))
  f.writeLine("Wette: " .. bet.label .. "; Einsatz: " .. stake)
  if extra then f.writeLine(extra) end
  f.writeLine("PIN wird nicht gespeichert. Siehe README.md zur manuellen Klaerung.")
  f.close()
end
local function clearJournal() if fs.exists(CONFIG.journal) then fs.delete(CONFIG.journal) end end
local function bank(command, account, stake, pin)
  local msg = command == "bal" and {"bal",account,CONFIG.atm,pin}
    or {command,account,stake,CONFIG.atm,pin}
  rednet.send(CONFIG.bankServer,msg,"banking")
  local deadline = os.clock() + CONFIG.bankTimeout
  while true do
    local remaining = deadline - os.clock()
    if remaining <= 0 then return nil,"Zeitueberschreitung" end
    local sender, response = rednet.receive("banking",remaining)
    if not sender then return nil,"Zeitueberschreitung" end
    if sender == CONFIG.bankServer and type(response) == "table" and response[1] == command .. "R" then
      if response[2] == true then return true,response[3] end
      if response[2] == false then return false,response[3] end
      return nil,"Unbekannte Bankantwort"
    end
  end
end
local function wins(bet,n)
  local kind = bet.kind
  if kind == "number" then return n == bet.value, 36 end
  if n == 0 then return false, 0 end
  if kind == "column" then return (n-1)%3+1 == bet.value, 3 end
  if kind == "dozen" then return math.floor((n-1)/12)+1 == bet.value, 3 end
  if kind == "low" then return n<=18,2 end
  if kind == "high" then return n>=19,2 end
  if kind == "even" then return n%2==0,2 end
  if kind == "odd" then return n%2==1,2 end
  if kind == "red" then return red[n] == true,2 end
  if kind == "black" then return not red[n],2 end
  return false,0
end
local function promptCredentials()
  term.setBackgroundColor(C.black); term.setTextColor(C.white); term.clear(); term.setCursorPos(1,1)
  print("ROULETTE - Anmeldung am Computer")
  print("Konto = Disk-ID deiner BlackjackMP-Bankkarte.")
  write("Konto-ID (leer = abbrechen): ")
  local raw = read()
  if raw == "" then return nil end
  local account = tonumber(raw)
  if not account or account < 0 or account ~= math.floor(account) then print("Ungueltige Konto-ID."); return nil end
  write("5-stellige PIN (Eingabe unsichtbar): ")
  local pin = read("*")
  if not pin:match("^%d%d%d%d%d$") then print("PIN muss 5 Ziffern haben."); return nil end
  term.clear(); term.setCursorPos(1,1)
  return account,pin
end
local function play()
  if not selected then status="Bitte zuerst ein Wettfeld waehlen"; return end
  status="Konto und PIN am Computer eingeben"; draw()
  local account,pin=promptCredentials()
  if not account then status="Anmeldung abgebrochen / ungueltig"; return end
  status="Bank prueft Konto ..."; draw()
  local ok, balance=bank("bal",account,nil,pin)
  if ok ~= true then status="Bank-Anmeldung fehlgeschlagen: " .. tostring(balance); return end
  if not tonumber(balance) or tonumber(balance)<amount then status="Nicht genug Guthaben"; return end
  journal("ABBUCHUNG GESENDET ODER VORBEREITET",account,selected,amount)
  ok, balance=bank("wit",account,amount,pin)
  if ok == false then clearJournal(); status="Einsatz abgelehnt: " .. tostring(balance); return end
  if ok == nil then error("Abbuchung unklar. Journal und Bankkonto pruefen, NICHT erneut senden!",0) end
  journal("EINSATZ ABGEBUCHT, RUNDE NOCH NICHT ABGERECHNET",account,selected,amount)
  local index=math.random(1,37)
  local target=wheel[index]
  local winning,multiplier=wins(selected,target)
  journal("ERGEBNIS FESTGELEGT, AUSZAHLUNG NOCH NICHT GESENDET",account,selected,amount,
    "Ergebnis: " .. target .. "; Auszahlung inklusive Einsatz: " .. (winning and amount*multiplier or 0))
  local finalRotation=0
  status="Keine weiteren Einsaetze!"
  draw()
  sound("bass",0.8,5)
  for frame=1,90 do
    local t=frame/90
    finalRotation=frame*0.16
    local ballAngle
    ballAngle=-frame*(0.6-0.35*t)
    if frame > 72 then
      local targetAngle=finalRotation+(index-1)*TWO_PI/37
      local delta=(targetAngle-ballAngle+math.pi)%TWO_PI-math.pi
      ballAngle=ballAngle+delta*(frame-72)/18
    end
    drawWheel(finalRotation,ballAngle,0.83-0.10*t)
    if frame%3==0 then sound("hat",0.35,math.floor(10+8*t)) end
    sleep(0.05 + 0.09*t*t)
  end
  result=target
  restingRotation, restingBall = finalRotation, finalRotation+(index-1)*TWO_PI/37
  if winning then
    local payout=amount*multiplier
    journal("AUSZAHLUNG GESENDET ODER VORBEREITET",account,selected,amount,
      "Ergebnis: " .. target .. "; Auszahlung inklusive Einsatz: " .. payout)
    status="Gewonnen! Auszahlung: " .. payout; draw(finalRotation,finalRotation+(index-1)*TWO_PI/37,0.73)
    sound("bell",1,14)
    ok,balance=bank("dep",account,payout,pin)
    if ok ~= true then
      error("Auszahlung nicht bestaetigt (" .. tostring(balance) .. "). Journal und Bankkonto manuell pruefen!",0)
    end
    clearJournal()
    status="Gewonnen! " .. payout .. " gutgeschrieben"
  else
    clearJournal()
    status="Leider verloren. Neue Wette waehlen."
    sound("bass",0.8,4)
  end
  pin=nil
  draw(finalRotation,finalRotation+(index-1)*TWO_PI/37,0.73)
end

if fs.exists(CONFIG.journal) then
  error("Offener Bankvorgang in " .. CONFIG.journal .. ". Vor Neustart manuell klaeren; siehe README.md.",0)
end
math.randomseed((os.epoch and os.epoch("utc") or math.floor(os.clock()*1000)) % 2147483647)
draw()
while true do
  local _,side,x,y=os.pullEvent("monitor_touch")
  if side == CONFIG.monitor then
    for _,b in ipairs(buttons) do
      if x>=b.x and x<b.x+b.w and y>=b.y and y<b.y+b.h then
        sound("hat",0.4,15)
        if b.bet.kind == "amount" then
          amount=math.max(CONFIG.minBet,math.min(CONFIG.maxBet,amount+b.bet.value))
        elseif b.bet.kind == "spin" then
          play()
        else
          selected=b.bet
          status="Wette gewaehlt: " .. selected.label
        end
        draw()
        break
      end
    end
  end
end
