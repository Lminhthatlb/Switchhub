-- ╔══════════════════════════════════════════════════════════════╗
-- ║         BOUNTY HUNTER PRO  v10  —  BLOX FRUITS              ║
-- ║  Fly: Bay thẳng đến target, không rớt, gravity neutralized  ║
-- ║  Target: 1 kill/người → blacklist → hop server 100%         ║
-- ║  Attack: 2 lần/s | Skill delay 0.1s                         ║
-- ║  Webhook: tích hợp ngoài getgenv().Config                   ║
-- ║  Noclip: bật ngay khi chạy script                           ║
-- ╚══════════════════════════════════════════════════════════════╝
repeat task.wait() until game:IsLoaded() and game.Players.LocalPlayer

-- ══════════════════ SERVICES ══════════════════
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS        = game:GetService("UserInputService")
local HttpSvc    = game:GetService("HttpService")
local StarterGui = game:GetService("StarterGui")
local RS         = game:GetService("ReplicatedStorage")
local TS         = game:GetService("TeleportService")
local VIM        = game:GetService("VirtualInputManager")

local LP  = Players.LocalPlayer
local Cam = workspace.CurrentCamera

-- ══════════════════ CONFIG ══════════════════
-- ══════════════════ WEBHOOK CONFIG ══════════════════
-- Hỗ trợ cả hardcode lẫn getgenv().Config từ script ngoài
local WEBHOOK = ""
do
    -- Ưu tiên getgenv().Config.Url nếu script ngoài đã set
    local ok, extUrl = pcall(function()
        return getgenv().Config and getgenv().Config.Url or ""
    end)
    if ok and extUrl and extUrl ~= "" then
        WEBHOOK = extUrl
    else
        WEBHOOK = "https://discord.com/api/webhooks/1469948530797056167/gbo1gydJW8fR3Gqa6RRkq3UlDdKBEJzPFIr0rifW0Kr99esDathq6CbTVz9pMvsDVGXd"
    end
end

getgenv().BHP = getgenv().BHP or {
    Team         = "Pirates",
    FlySpeed     = 350,          -- [FIX] tween 350 studs/s — dưới ngưỡng anticheat
    HoverHeight  = 3500,         -- độ cao khi hop/safezone
    ChaseTimeout = 120,          -- giây trước khi timeout 1 target
    SwapInterval = 5,            -- giây đổi vũ khí
    AttackRange  = 18,           -- khoảng cách M1
    AttackDelay  = {0.45, 0.55}, -- [UPDATE] 2 lần/s (~0.5s) thay vì 0.45-0.75
    SafeZone     = {LowPct=0.50, FullPct=0.80},
    HopDelay     = 2,
    -- [UPDATE] Skill delay spam 0.1s
    MeleeSkills  = {
        Z={on=true, hold=0.1, dMin=0.1, dMax=0.15},
        X={on=true, hold=0.1, dMin=0.1, dMax=0.15},
        C={on=true, hold=0.1, dMin=0.1, dMax=0.15},
    },
    SwordSkills  = {
        Z={on=true, hold=0.1, dMin=0.1, dMax=0.15},
        X={on=true, hold=0.1, dMin=0.1, dMax=0.15},
    },
    -- Aimbot
    Aim = {
        Enabled      = true,
        Part         = "Head",        -- Head cho chính xác, HumanoidRootPart nếu muốn ổn hơn
        FOV          = 200,
        Smoothness   = 0.055,
        SkillSmooth  = 0.14,
        PredBase     = 0.10,          -- hệ số prediction
        VelSamples   = 10,            -- samples velocity để smooth
        ShowFOV      = true,
        ShowLine     = true,
        ShowArrow    = true,
    },
}
local C = getgenv().BHP

-- ══════════════════ STATE ══════════════════
local S = {
    Running       = true,
    Target        = nil,
    TargetTimer   = 0,
    TargetReached = false,
    InSafeZone    = false,
    UIVisible     = true,
    KillCount     = 0,
    Blacklist     = {},        -- {[userId]=true}
    HopBusy       = false,
    Status        = "hunting", -- "hunting"|"hopping"
    JobId         = game.JobId,
    VisitedSvs    = {},
    CurWeapon     = "Melee",
    SwapTimer     = 0,
    SkillActive   = false,
    SkillThreads  = {},
    LastWType     = "",
    LastKillName  = "",
    KillNameT     = 0,
    HopTimer      = 0,
    Flying        = false,
}

-- ══════════════════ UTIL ══════════════════
local function Char()  return LP.Character end
local function HRP()   local c=Char(); return c and c:FindFirstChild("HumanoidRootPart") end
local function Hum()   local c=Char(); return c and c:FindFirstChild("Humanoid") end
local function Rnd(a,b) return a + math.random()*(b-a) end

local function Alive(p)
    if not p or not p.Character then return false end
    local h=p.Character:FindFirstChild("Humanoid")
    return h and h.Health>0
end

local function GetBounty(p)
    local ok,v=pcall(function()
        return p:GetAttribute("Bounty")
            or (p.leaderstats and p.leaderstats:FindFirstChild("Bounty") and p.leaderstats.Bounty.Value)
            or 0
    end)
    return ok and (v or 0) or 0
end

-- ══════════════════ NOCLIP — BẬT NGAY KHI CHẠY SCRIPT ══════════════════
-- [UPDATE] Noclip luôn bật, không cần toggle, không cần đang bay
RunService.Stepped:Connect(function()
    local c=Char(); if not c then return end
    for _,p in ipairs(c:GetDescendants()) do
        if p:IsA("BasePart") then p.CanCollide=false end
    end
end)

-- ══════════════════ FLY — Bay thẳng đến target, không rớt ══════════════════
-- Không dùng BodyVelocity/BodyGyro/PlatformStand → anticheat safe
-- Bay thẳng đến đích theo vector 3D, CFrame mỗi Heartbeat
-- Gravity bị neutralize bằng cách set CFrame trực tiếp (không để physics can thiệp)
local FlyVel = Vector3.zero

RunService.Heartbeat:Connect(function(dt)
    if not S.Running then return end
    local hrp = HRP(); local hum = Hum()
    if not hrp or not hum then S.Flying = false; return end

    -- Neutralize gravity hoàn toàn: reset AssemblyLinearVelocity mỗi frame
    -- để nhân vật không bị kéo xuống đất
    pcall(function() hrp.AssemblyLinearVelocity = Vector3.zero end)

    local dest = nil

    if S.Status == "hopping" or S.InSafeZone then
        local hy = C.HoverHeight
        if S.InSafeZone and S.Target and Alive(S.Target) then
            local th = S.Target.Character:FindFirstChild("HumanoidRootPart")
            if th then hy = th.Position.Y + 400 end
        end
        dest = Vector3.new(hrp.Position.X, hy, hrp.Position.Z)

    elseif S.Target and Alive(S.Target) then
        local th = S.Target.Character:FindFirstChild("HumanoidRootPart")
        if th then
            -- Bay thẳng đến target + prediction nhỏ
            local vel = th.AssemblyLinearVelocity
            dest = th.Position + vel * 0.06 + Vector3.new(0, 2.5, 0)
        end
    end

    if not dest then
        FlyVel = Vector3.zero
        S.Flying = false
        return
    end

    local myPos = hrp.Position
    local delta = dest - myPos
    local dist  = delta.Magnitude

    -- Đã đến đích
    if dist < 3.5 then
        FlyVel = Vector3.zero
        S.Flying = false
        if S.Target and not S.InSafeZone and not S.TargetReached then
            S.TargetReached = true; S.TargetTimer = tick()
        end
        -- Giữ vị trí hiện tại, không để rớt
        pcall(function() hrp.CFrame = CFrame.new(myPos, myPos + hrp.CFrame.LookVector) end)
        return
    end

    S.Flying = true
    local dir   = delta.Unit
    -- Tốc độ tween: giảm dần khi gần (smooth docking), max 350 anti-kick
    local speed = math.clamp(dist * 5, 80, C.FlySpeed)
    -- Lerp velocity mượt, không teleport đột ngột
    FlyVel = FlyVel:Lerp(dir * speed, math.min(dt * 10, 1))

    local newPos = myPos + FlyVel * dt
    -- LookAt target theo XZ để nhân vật không nghiêng dọc khi bay lên/xuống
    local lookAt = newPos + Vector3.new(FlyVel.X, 0, FlyVel.Z).Unit *
                   (Vector3.new(FlyVel.X, 0, FlyVel.Z).Magnitude > 0.5 and 1 or 0)
    if (lookAt - newPos).Magnitude < 0.01 then lookAt = newPos + hrp.CFrame.LookVector end

    hrp.CFrame = CFrame.new(newPos, lookAt)
end)

-- ══════════════════ TARGET SYSTEM (Random Pick) ══════════════════
local function GetTargetList()
    local list={}
    for _,p in ipairs(Players:GetPlayers()) do
        if p~=LP and Alive(p) and not S.Blacklist[p.UserId] then
            table.insert(list,p)
        end
    end
    return list
end

local function PickBestTarget(exclude)
    local list=GetTargetList()
    local filtered={}
    for _,p in ipairs(list) do
        if p~=exclude then table.insert(filtered,p) end
    end
    if #filtered==0 then return nil end
    return filtered[math.random(1,#filtered)]
end

-- ══════════════════ WEAPON DETECTION ══════════════════
local SWORD_KW={
    "cutlass","dual katana","katana","iron mace","shark saw","triple katana",
    "twin hooks","dragon trident","dual-headed blade","dual headed blade",
    "flail","gravity blade","longsword","pipe","soul cane","trident",
    "wardens sword","bisento","buddy sword","canvander","dark dagger",
    "dragonheart","fox lamp","koko","midnight blade","oroshi","pole",
    "rengoku","saber","saishi","shark anchor","shizu","spikey trident",
    "tushita","yama","cursed dual katana","dark blade","hallow scythe",
    "true triple katana","triple dark blade","sword","blade","scythe",
}
local MELEE_KW={
    "dark step","electric","water kung fu","dragon breath","superhuman",
    "death step","electric claw","sharkman karate","dragon talon",
    "godhuman","sanguine art","sanguine","karate","fist","kick","punch","talon",
}

local function WType(tool)
    if not tool then return "Melee" end
    local wt=tool:GetAttribute("WeaponType"); if wt then return wt end
    local n=tool.Name:lower()
    for _,k in ipairs(SWORD_KW) do if n:find(k,1,true) then return "Sword" end end
    for _,k in ipairs(MELEE_KW) do if n:find(k,1,true) then return "Melee" end end
    return "Melee"
end

local function FindTool(wt)
    local c=Char(); if not c then return nil end
    local held=c:FindFirstChildOfClass("Tool")
    if held and WType(held)==wt then return held end
    for _,t in ipairs(LP.Backpack:GetChildren()) do
        if t:IsA("Tool") and WType(t)==wt then return t end
    end
    return nil
end

local function Equip(wt)
    local t=FindTool(wt)
    if t then
        pcall(function() local h=Hum(); if h then h:EquipTool(t) end end)
        S.CurWeapon=wt; return true
    end
    return false
end

-- ══════════════════ SKILL SYSTEM ══════════════════
local function StopSkills()
    for k,v in pairs(S.SkillThreads) do
        if type(v)=="thread" then pcall(task.cancel,v) end
        S.SkillThreads[k]=nil
    end
    S.SkillActive=false
end

local function PressKey(kc,hold)
    task.spawn(function()
        pcall(function() VIM:SendKeyEvent(true, kc,false,game) end)
        task.wait(math.max(hold or 0,0.05))
        pcall(function() VIM:SendKeyEvent(false,kc,false,game) end)
    end)
end

local function StartSkills(wt)
    StopSkills()
    local tbl = wt=="Melee" and C.MeleeSkills or C.SwordSkills
    if not tbl then return end
    S.SkillActive=true
    for keyName,cfg in pairs(tbl) do
        if cfg.on then
            local kc=Enum.KeyCode[keyName]
            if kc then
                S.SkillThreads[keyName]=task.spawn(function()
                    task.wait(Rnd(0,0.4)) -- offset ban đầu
                    while S.AttackEnabled and S.Running
                          and not S.InSafeZone and S.Status~="hopping" do
                        if Alive(S.Target) then PressKey(kc,cfg.hold) end
                        task.wait(Rnd(cfg.dMin,cfg.dMax))
                    end
                    pcall(function() VIM:SendKeyEvent(false,kc,false,game) end)
                end)
            end
        end
    end
end

-- ══════════════════ AUTO ATTACK — GIỮ NGUYÊN (VIM M1) ══════════════════
S.AttackEnabled = true
task.spawn(function()
    while true do
        pcall(function()
            task.wait(Rnd(C.AttackDelay[1], C.AttackDelay[2]))
            if not S.AttackEnabled or not S.Running or S.InSafeZone then return end
            if S.Status=="hopping" then return end
            if not Alive(S.Target) then return end

            local hrp2=HRP(); if not hrp2 then return end
            local th=S.Target.Character:FindFirstChild("HumanoidRootPart")
            if not th then return end
            if (th.Position-hrp2.Position).Magnitude > C.AttackRange then return end

            -- Đổi vũ khí
            if tick()-S.SwapTimer >= C.SwapInterval then
                S.SwapTimer=tick()
                local nw = S.CurWeapon=="Melee" and "Sword" or "Melee"
                if not Equip(nw) then Equip(S.CurWeapon) end
                task.wait(0.25)
            end

            local c2=Char(); if not c2 then return end
            local tool=c2:FindFirstChildOfClass("Tool"); if not tool then return end
            local wt=WType(tool)
            if wt~=S.LastWType then
                S.LastWType=wt
                task.spawn(function() StartSkills(wt) end)
            end

            -- M1 click — GIỮ NGUYÊN
            pcall(function()
                VIM:SendMouseButtonEvent(0,0,0,true, game,1)
                task.wait(0.07)
                VIM:SendMouseButtonEvent(0,0,0,false,game,1)
            end)
        end)
    end
end)

-- ══════════════════ SAFE ZONE ══════════════════
task.spawn(function()
    while task.wait(0.3) do
        if not S.Running then break end
        local hum2=Hum(); if not hum2 or hum2.Health<=0 then continue end
        local pct=hum2.MaxHealth>0 and hum2.Health/hum2.MaxHealth or 1
        if not S.InSafeZone and pct<C.SafeZone.LowPct then
            S.InSafeZone=true; S.AttackEnabled=false; StopSkills()
        elseif S.InSafeZone and pct>=C.SafeZone.FullPct then
            S.InSafeZone=false; S.AttackEnabled=true
        end
    end
end)

-- ══════════════════ AUTO BUSO HAKI ══════════════════
task.spawn(function()
    while task.wait(Rnd(2.5,4.0)) do
        if not S.Running then break end
        pcall(function()
            local c3=Char()
            if c3 and not c3:FindFirstChild("HasBuso") then
                local cf=RS.Remotes and RS.Remotes:FindFirstChild("CommF_")
                if cf then cf:InvokeServer("Buso") end
            end
        end)
    end
end)

-- ══════════════════ AUTO KEN HAKI (Observation) ══════════════════
task.spawn(function()
    while task.wait(Rnd(5,8)) do
        if not S.Running then break end
        pcall(function()
            VIM:SendKeyEvent(true, Enum.KeyCode.E,false,game)
            task.wait(0.06)
            VIM:SendKeyEvent(false,Enum.KeyCode.E,false,game)
        end)
    end
end)

-- ══════════════════ AUTO RACE V3 ══════════════════
task.spawn(function()
    while task.wait(Rnd(3.5,5.5)) do
        if not S.Running then break end
        pcall(function()
            local ce=RS.Remotes and RS.Remotes:FindFirstChild("CommE")
            if ce then ce:FireServer("ActivateAbility") end
        end)
    end
end)

-- ══════════════════ AUTO RACE V4 ══════════════════
task.spawn(function()
    while task.wait(1) do
        if not S.Running then break end
        pcall(function()
            local c4=Char(); if not c4 then return end
            local en=c4:FindFirstChild("RaceEnergy")
            local tr=c4:FindFirstChild("RaceTransformed")
            if en and tr and en.Value>=1 and not tr.Value then
                VIM:SendKeyEvent(true, Enum.KeyCode.Y,false,game)
                task.wait(0.1)
                VIM:SendKeyEvent(false,Enum.KeyCode.Y,false,game)
                task.wait(5)
            end
            local rem=RS:FindFirstChild("Remotes")
            local v4r=rem and rem:FindFirstChild("ActivateV4")
            if v4r then v4r:FireServer() end
        end)
    end
end)

-- ══════════════════ AUTO RANDOM & STORE FRUIT ══════════════════
local FRUITS={
    {"Rocket Fruit","Rocket-Rocket"},{"Spin Fruit","Spin-Spin"},
    {"Blade Fruit","Blade-Blade"},{"Spring Fruit","Spring-Spring"},
    {"Bomb Fruit","Bomb-Bomb"},{"Smoke Fruit","Smoke-Smoke"},
    {"Spike Fruit","Spike-Spike"},{"Flame Fruit","Flame-Flame"},
    {"Eagle Fruit","Eagle-Eagle"},{"Ice Fruit","Ice-Ice"},
    {"Sand Fruit","Sand-Sand"},{"Dark Fruit","Dark-Dark"},
    {"Diamond Fruit","Diamond-Diamond"},{"Light Fruit","Light-Light"},
    {"Rubber Fruit","Rubber-Rubber"},{"Creation Fruit","Creation-Creation"},
    {"Ghost Fruit","Ghost-Ghost"},{"Magma Fruit","Magma-Magma"},
    {"Quake Fruit","Quake-Quake"},{"Buddha Fruit","Buddha-Buddha"},
    {"Love Fruit","Love-Love"},{"Spider Fruit","Spider-Spider"},
    {"Sound Fruit","Sound-Sound"},{"Phoenix Fruit","Phoenix-Phoenix"},
    {"Portal Fruit","Portal-Portal"},{"Lightning Fruit","Lightning-Lightning"},
    {"Pain Fruit","Pain-Pain"},{"Blizzard Fruit","Blizzard-Blizzard"},
    {"Gravity Fruit","Gravity-Gravity"},{"Mammoth Fruit","Mammoth-Mammoth"},
    {"T-Rex Fruit","T-Rex-T-Rex"},{"Dough Fruit","Dough-Dough"},
    {"Shadow Fruit","Shadow-Shadow"},{"Venom Fruit","Venom-Venom"},
    {"Gas Fruit","Gas-Gas"},{"Control Fruit","Control-Control"},
    {"Spirit Fruit","Spirit-Spirit"},{"Leopard Fruit","Leopard-Leopard"},
    {"Yeti Fruit","Yeti-Yeti"},{"Kitsune Fruit","Kitsune-Kitsune"},
    {"Dragon Fruit","Dragon-Dragon"},
}
local FruitTxt=""

local function StoreFruit()
    pcall(function()
        local c5=Char(); local bp=LP:FindFirstChild("Backpack")
        if not c5 or not bp then return end
        local cf=RS.Remotes and RS.Remotes:FindFirstChild("CommF_"); if not cf then return end
        for _,e in ipairs(FRUITS) do
            local fn,fid=e[1],e[2]
            local f=bp:FindFirstChild(fn) or c5:FindFirstChild(fn)
            if f then
                pcall(function() cf:InvokeServer("StoreFruit",fid,f) end)
                task.wait(0.35)
                pcall(function() cf:InvokeServer("StoreFruit",fid,f) end)
                FruitTxt="✅ Stored: "..fn; break
            end
        end
    end)
end

local function RandomFruit()
    pcall(function()
        local cf=RS.Remotes and RS.Remotes:FindFirstChild("CommF_")
        if cf then cf:InvokeServer("Cousin","Buy"); FruitTxt="🎲 Random..." end
    end)
end

task.spawn(function() task.wait(4); RandomFruit(); task.wait(1); StoreFruit() end)
task.spawn(function()
    while task.wait(45) do
        if not S.Running then break end
        if S.Status=="hopping" then continue end
        RandomFruit(); task.wait(1); StoreFruit()
    end
end)
LP.Backpack.ChildAdded:Connect(function(ch)
    if ch:IsA("Tool") then task.wait(0.5); StoreFruit() end
end)

-- ══════════════════ WEBHOOK ══════════════════
local function Hook(name,bounty)
    if WEBHOOK=="" then return end
    pcall(function()
        game:HttpPost(WEBHOOK, HttpSvc:JSONEncode({embeds={{
            title="🏴‍☠️ Bounty Kill",
            description=string.format("**Killed:** %s\n**Bounty:** 💰 %s", name, tostring(bounty)),
            color=0xFF4500,
            footer={text="BountyHunter Pro v8"}
        }}}),false,"application/json")
    end)
end

-- ══════════════════ SERVER HOP ══════════════════
local function HopServer()
    if S.HopBusy then return end
    S.HopBusy=true; S.Status="hopping"; S.HopTimer=tick()
    StopSkills()
    task.spawn(function()
        task.wait(5)
        while S.Running do
            local ok,res=pcall(function()
                return HttpSvc:JSONDecode(game:HttpGet(
                    "https://games.roblox.com/v1/games/"..game.PlaceId
                    .."/servers/Public?sortOrder=Desc&limit=100"))
            end)
            if ok and res and res.data then
                local svs={}
                for _,sv in ipairs(res.data) do
                    if sv.id~=S.JobId and not S.VisitedSvs[sv.id]
                       and sv.playing and sv.playing>8 then
                        table.insert(svs,sv)
                    end
                end
                if #svs==0 then
                    for _,sv in ipairs(res.data) do
                        if sv.id~=S.JobId and not S.VisitedSvs[sv.id]
                           and sv.playing and sv.playing>0 then
                            table.insert(svs,sv)
                        end
                    end
                end
                if #svs==0 then S.VisitedSvs={}
                else
                    local ch=svs[math.random(1,#svs)]
                    S.VisitedSvs[ch.id]=true
                    local h=pcall(function() TS:TeleportToPlaceInstance(game.PlaceId,ch.id,LP) end)
                    if h then task.wait(10) end
                end
            end
            task.wait(C.HopDelay)
        end
    end)
end

-- ══════════════════ JOIN TEAM ══════════════════
local function JoinTeam()
    pcall(function()
        local cf=RS.Remotes and RS.Remotes:FindFirstChild("CommF_")
        if cf then cf:InvokeServer("SetTeam",C.Team) end
    end)
    pcall(function()
        local tn=C.Team:lower()
        for _,t in ipairs(game.Teams:GetTeams()) do
            if t.Name:lower():find(tn,1,true) then
                local r=(RS.Remotes and RS.Remotes:FindFirstChild("JoinTeam"))
                    or RS:FindFirstChild("JoinTeam")
                if r then r:FireServer(t) end
            end
        end
    end)
end

-- ══════════════════ MAIN HUNT LOOP ══════════════════
-- [FIX] Mỗi người chỉ kill 1 lần → blacklist ngay → nếu hết người = hop server 100%
--        Skip cũng hop server 100% (không tìm lại server cũ)
task.spawn(function()
    task.wait(3); JoinTeam()
    while S.Running do
        pcall(function()
            task.wait(0.18)
            if S.Status=="hopping" or S.InSafeZone then return end

            -- Target chết → kill + blacklist ngay lập tức → bắt buộc hop
            if S.Target and not Alive(S.Target) then
                S.KillCount=S.KillCount+1
                S.LastKillName=S.Target.Name; S.KillNameT=tick()
                Hook(S.Target.Name, GetBounty(S.Target))
                -- [FIX] Blacklist target đã kill, không kill lại bao giờ
                S.Blacklist[S.Target.UserId]=true
                S.Target=nil; StopSkills(); S.SkillThreads={}; S.LastWType=""

                -- [FIX] Tìm target mới, nếu không còn ai → hop server ngay
                local nxt = PickBestTarget(nil)
                if nxt then
                    S.Target=nxt; S.TargetTimer=tick(); S.TargetReached=false; S.Status="hunting"
                    task.spawn(function() Equip("Melee") end)
                else
                    -- Hết người chưa kill → bay lên trời rồi hop server
                    task.spawn(function()
                        local hrp2=HRP()
                        if hrp2 then
                            -- Bay lên cao trước khi hop (hiệu ứng bay lên trời)
                            local t0=tick()
                            while tick()-t0 < 2 do
                                task.wait(0.05)
                                local h=HRP(); if not h then break end
                                h.CFrame = h.CFrame + Vector3.new(0, 50, 0)
                            end
                        end
                        HopServer()
                    end)
                end
                return
            end

            -- Tìm target mới nếu chưa có
            if not S.Target then
                S.Target=PickBestTarget(nil)
                if S.Target then
                    S.TargetTimer=tick(); S.TargetReached=false; S.Status="hunting"
                    task.spawn(function() Equip("Melee") end)
                else
                    -- [FIX] Không còn target hợp lệ → hop server ngay (100%)
                    HopServer(); return
                end
            end

            -- Timeout → blacklist → tìm hoặc hop
            if S.Target and (tick()-S.TargetTimer)>=C.ChaseTimeout then
                S.Blacklist[S.Target.UserId]=true
                StopSkills(); S.SkillThreads={}; S.LastWType=""
                S.Target=PickBestTarget(nil)
                if S.Target then
                    S.TargetTimer=tick(); S.TargetReached=false
                    task.spawn(function() Equip("Melee") end)
                else HopServer() end
            end
        end)
    end
end)

-- ══════════════════ AIMBOT — HEAD-LEAD AIM ══════════════════
local AimCfg  = C.Aim
local VelBuf  = {}   -- {[userId]={samples}}

local function SmoothVel(p)
    if not p or not p.Character then return Vector3.zero end
    local rp=p.Character:FindFirstChild("HumanoidRootPart"); if not rp then return Vector3.zero end
    local uid=p.UserId
    VelBuf[uid]=VelBuf[uid] or {}
    local buf=VelBuf[uid]
    table.insert(buf, rp.AssemblyLinearVelocity)
    if #buf>AimCfg.VelSamples then table.remove(buf,1) end
    local sum=Vector3.zero
    for _,v in ipairs(buf) do sum=sum+v end
    return sum/#buf
end

-- Tính điểm dẫn đầu động dựa vào khoảng cách + velocity
local function PredictedPos(p)
    if not p or not p.Character then return nil end
    local part = p.Character:FindFirstChild(AimCfg.Part)
               or p.Character:FindFirstChild("HumanoidRootPart")
    if not part then return nil end
    local hrp2=HRP(); if not hrp2 then return part.Position end
    local dist=(part.Position-hrp2.Position).Magnitude
    -- Prediction tỉ lệ khoảng cách (xa hơn → dẫn trước nhiều hơn)
    local predT=AimCfg.PredBase*(dist/60)
    local vel=SmoothVel(p)
    return part.Position + vel*predT
end

local FOVCircle=Drawing.new("Circle")
FOVCircle.Thickness=1.2; FOVCircle.Filled=false; FOVCircle.NumSides=72
FOVCircle.Transparency=1

local AimDot=Drawing.new("Circle")
AimDot.Radius=4; AimDot.Filled=true; AimDot.Transparency=0.8
AimDot.Color=Color3.fromRGB(255,80,80); AimDot.Visible=false

local AimArrow=Drawing.new("Triangle")
AimArrow.Color=Color3.fromRGB(0,230,100); AimArrow.Filled=true
AimArrow.Transparency=0.35; AimArrow.Visible=false

local AimLine=Drawing.new("Line")
AimLine.Color=Color3.fromRGB(255,200,0); AimLine.Thickness=1.2
AimLine.Transparency=0.45; AimLine.Visible=false

RunService.RenderStepped:Connect(function()
    local mp=UIS:GetMouseLocation()

    -- FOV circle
    FOVCircle.Visible = AimCfg.ShowFOV and AimCfg.Enabled
    if FOVCircle.Visible then
        FOVCircle.Position=mp; FOVCircle.Radius=AimCfg.FOV
        -- Warna: merah kalau ada target, biru kalau tidak
        FOVCircle.Color = Alive(S.Target)
            and Color3.fromRGB(255,60,60)
            or  Color3.fromRGB(80,160,255)
    end

    if not AimCfg.Enabled then
        AimDot.Visible=false; AimArrow.Visible=false; AimLine.Visible=false; return
    end

    -- Chọn aim target
    local aimT = Alive(S.Target) and S.Target or nil
    if not aimT then
        -- Tìm target gần crosshair nhất trong FOV, ưu tiên HP thấp
        local best,bestSc=nil,math.huge
        for _,p in ipairs(Players:GetPlayers()) do
            if p~=LP and Alive(p) then
                local rp=p.Character:FindFirstChild("HumanoidRootPart")
                if rp then
                    local sp,on=Cam:WorldToViewportPoint(rp.Position)
                    if on then
                        local d=(Vector2.new(sp.X,sp.Y)-mp).Magnitude
                        local ph=p.Character:FindFirstChild("Humanoid")
                        local sc=d*(ph and ph.MaxHealth>0 and (ph.Health/ph.MaxHealth+0.2) or 1)
                        if d<=AimCfg.FOV and sc<bestSc then bestSc=sc; best=p end
                    end
                end
            end
        end
        aimT=best
    end

    if not aimT then
        AimDot.Visible=false; AimArrow.Visible=false; AimLine.Visible=false; return
    end

    local predicted=PredictedPos(aimT)
    if not predicted then
        AimDot.Visible=false; AimArrow.Visible=false; AimLine.Visible=false; return
    end

    -- Camera lerp
    local smooth=S.SkillActive and AimCfg.SkillSmooth or AimCfg.Smoothness
    pcall(function()
        Cam.CFrame=Cam.CFrame:Lerp(CFrame.new(Cam.CFrame.Position,predicted),smooth)
    end)

    local sp,on=Cam:WorldToViewportPoint(predicted)
    local center=Vector2.new(Cam.ViewportSize.X/2,Cam.ViewportSize.Y/2)

    -- Aim dot tại điểm predicted
    local sp2d=Vector2.new(sp.X,sp.Y)
    AimDot.Position=sp2d; AimDot.Visible=on

    if on then
        -- Line từ center → target
        if AimCfg.ShowLine then
            AimLine.From=center; AimLine.To=sp2d; AimLine.Visible=true
        else AimLine.Visible=false end

        -- Arrow hướng
        if AimCfg.ShowArrow then
            local ud=(sp2d-center).Magnitude>0 and (sp2d-center).Unit or Vector2.new(0,-1)
            local tip=center+ud*math.min((sp2d-center).Magnitude,90)
            local perp=Vector2.new(-ud.Y,ud.X)
            AimArrow.PointA=tip; AimArrow.PointB=tip-ud*18+perp*8; AimArrow.PointC=tip-ud*18-perp*8
            AimArrow.Visible=true
        else AimArrow.Visible=false end
    else
        -- Off-screen arrow
        AimLine.Visible=false
        if AimCfg.ShowArrow then
            local sp3,_=Cam:WorldToViewportPoint(predicted)
            local ed=(Vector2.new(sp3.X,sp3.Y)-center).Unit
            local edge=center+ed*120
            local perp=Vector2.new(-ed.Y,ed.X)
            AimArrow.PointA=edge; AimArrow.PointB=edge-ed*18+perp*8; AimArrow.PointC=edge-ed*18-perp*8
            AimArrow.Visible=true
        else AimArrow.Visible=false end
    end
end)

-- ══════════════════ ESP ══════════════════
local ESPs={}
local function MakeESP(p)
    if ESPs[p] then return end
    local bg=Instance.new("BillboardGui")
    bg.Size=UDim2.new(0,170,0,52); bg.StudsOffset=Vector3.new(0,4,0); bg.AlwaysOnTop=true
    -- Tên
    local nL=Instance.new("TextLabel",bg)
    nL.Size=UDim2.new(1,0,0.5,0); nL.BackgroundTransparency=1
    nL.TextStrokeTransparency=0.1; nL.Font=Enum.Font.GothamBold; nL.TextScaled=true
    -- Khoảng cách + HP
    local dL=Instance.new("TextLabel",bg)
    dL.Size=UDim2.new(1,0,0.3,0); dL.Position=UDim2.new(0,0,0.5,0)
    dL.BackgroundTransparency=1; dL.TextColor3=Color3.fromRGB(210,210,210)
    dL.TextStrokeTransparency=0.1; dL.Font=Enum.Font.Gotham; dL.TextScaled=true
    -- HP bar mini
    local hbg=Instance.new("Frame",bg)
    hbg.Size=UDim2.new(0.8,0,0.12,0); hbg.Position=UDim2.new(0.1,0,0.88,0)
    hbg.BackgroundColor3=Color3.fromRGB(40,40,40); hbg.BorderSizePixel=0
    Instance.new("UICorner",hbg).CornerRadius=UDim.new(1,0)
    local hbar=Instance.new("Frame",hbg)
    hbar.Size=UDim2.new(1,0,1,0); hbar.BackgroundColor3=Color3.fromRGB(80,255,80)
    hbar.BorderSizePixel=0
    Instance.new("UICorner",hbar).CornerRadius=UDim.new(1,0)

    ESPs[p]={Gui=bg,N=nL,D=dL,HBar=hbar}

    RunService.RenderStepped:Connect(function()
        local ch=p.Character
        if not ch then return end
        local rp=ch:FindFirstChild("HumanoidRootPart"); if not rp then return end
        bg.Parent=rp
        local myHRP=HRP(); if not myHRP then return end
        local dist=math.floor((rp.Position-myHRP.Position).Magnitude)
        local ph2=ch:FindFirstChild("Humanoid")
        local hpPct=ph2 and ph2.MaxHealth>0 and (ph2.Health/ph2.MaxHealth) or 1
        local isT   = S.Target==p
        local isBL  = S.Blacklist[p.UserId]
        -- Tên
        nL.Text=p.Name..(isT and " 🎯" or isBL and " ✗" or "")
        nL.TextColor3 = isT and Color3.fromRGB(255,60,60)
            or isBL and Color3.fromRGB(110,110,110)
            or Color3.fromRGB(255,215,50)
        -- Distance + HP%
        dL.Text=string.format("%d studs  |  %d%%", dist, math.floor(hpPct*100))
        -- HP bar
        hbar.Size=UDim2.new(math.clamp(hpPct,0,1),0,1,0)
        hbar.BackgroundColor3 = hpPct>0.5 and Color3.fromRGB(80,255,80)
            or hpPct>0.25 and Color3.fromRGB(255,200,50) or Color3.fromRGB(255,50,50)
    end)
end
for _,p in ipairs(Players:GetPlayers()) do if p~=LP then MakeESP(p) end end
Players.PlayerAdded:Connect(MakeESP)
Players.PlayerRemoving:Connect(function(p)
    if ESPs[p] then if ESPs[p].Gui then ESPs[p].Gui:Destroy() end; ESPs[p]=nil end
end)

-- ══════════════════ UI ══════════════════
do
    local og=LP.PlayerGui:FindFirstChild("BountyUI"); if og then og:Destroy() end
    local SG=Instance.new("ScreenGui",LP.PlayerGui)
    SG.Name="BountyUI"; SG.ResetOnSpawn=false
    SG.ZIndexBehavior=Enum.ZIndexBehavior.Sibling; SG.IgnoreGuiInset=true

    -- Background avatar
    local fbg=Instance.new("ImageLabel",SG)
    fbg.Size=UDim2.new(1,0,1,0); fbg.BackgroundTransparency=1
    fbg.Image="rbxthumb://type=AvatarHeadShot&id=16060333448&w=420&h=420"
    fbg.ImageTransparency=0.52; fbg.ScaleType=Enum.ScaleType.Stretch; fbg.ZIndex=1

    local ovl=Instance.new("Frame",SG)
    ovl.Size=UDim2.new(1,0,1,0); ovl.BackgroundColor3=Color3.fromRGB(0,0,8)
    ovl.BackgroundTransparency=0.56; ovl.BorderSizePixel=0; ovl.ZIndex=2

    -- Helper label
    local function Lbl(par,sz,pos,txt,col,fnt,zi)
        local l=Instance.new("TextLabel",par)
        l.Size=sz; l.Position=pos; l.BackgroundTransparency=1
        l.Text=txt; l.TextColor3=col; l.Font=fnt
        l.TextScaled=true; l.TextStrokeTransparency=0.25; l.ZIndex=zi
        return l
    end

    -- Title frame
    local TF=Instance.new("Frame",SG)
    TF.Size=UDim2.new(0,660,0,90); TF.Position=UDim2.new(0.5,-330,0.5,-180)
    TF.BackgroundTransparency=1; TF.ZIndex=10

    local SWL=Instance.new("TextLabel",TF)
    SWL.Size=UDim2.new(0,230,1,0); SWL.BackgroundTransparency=1
    SWL.Text="Switch"; SWL.TextColor3=Color3.fromRGB(100,215,255)
    SWL.Font=Enum.Font.Antique; SWL.TextScaled=true
    SWL.TextStrokeTransparency=0.1; SWL.TextStrokeColor3=Color3.fromRGB(255,255,255)
    SWL.ZIndex=11
    local sws=Instance.new("UIStroke",SWL)
    sws.Color=Color3.fromRGB(255,255,255); sws.Thickness=1.5; sws.Transparency=0.15

    local HRL=Instance.new("TextLabel",TF)
    HRL.Size=UDim2.new(0,430,1,0); HRL.Position=UDim2.new(0,230,0,0)
    HRL.BackgroundTransparency=1; HRL.Text=" Hub ( 30mEz )"
    HRL.TextColor3=Color3.fromRGB(100,215,255); HRL.Font=Enum.Font.GothamBlack
    HRL.TextScaled=true; HRL.TextStrokeTransparency=0.25; HRL.ZIndex=11

    -- Kill name (trắng, dưới Switch)
    local KNL=Instance.new("TextLabel",SG)
    KNL.Size=UDim2.new(0,660,0,30); KNL.Position=UDim2.new(0.5,-330,0.5,-86)
    KNL.BackgroundTransparency=1; KNL.Text=""
    KNL.TextColor3=Color3.fromRGB(255,255,255); KNL.Font=Enum.Font.GothamBold
    KNL.TextScaled=true; KNL.TextStrokeTransparency=0.2; KNL.ZIndex=10

    local Div=Instance.new("Frame",SG)
    Div.Size=UDim2.new(0,430,0,2); Div.Position=UDim2.new(0.5,-215,0.5,-80)
    Div.BackgroundColor3=Color3.fromRGB(80,180,255); Div.BackgroundTransparency=0.35
    Div.BorderSizePixel=0; Div.ZIndex=10

    local TL  = Lbl(SG,UDim2.new(0,530,0,34),UDim2.new(0.5,-265,0.5,-67),"Searching...",Color3.fromRGB(255,255,255),Enum.Font.GothamBold,10)
    local HPL = Lbl(SG,UDim2.new(0,530,0,28),UDim2.new(0.5,-265,0.5,-28),"Health: --",Color3.fromRGB(100,255,120),Enum.Font.Gotham,10)

    local HPBG=Instance.new("Frame",SG)
    HPBG.Size=UDim2.new(0,410,0,10); HPBG.Position=UDim2.new(0.5,-205,0.5,5)
    HPBG.BackgroundColor3=Color3.fromRGB(35,35,35); HPBG.BackgroundTransparency=0.15
    HPBG.BorderSizePixel=0; HPBG.ZIndex=10
    Instance.new("UICorner",HPBG).CornerRadius=UDim.new(1,0)
    local HPB=Instance.new("Frame",HPBG)
    HPB.Size=UDim2.new(1,0,1,0); HPB.BackgroundColor3=Color3.fromRGB(80,255,120)
    HPB.BorderSizePixel=0; HPB.ZIndex=11
    Instance.new("UICorner",HPB).CornerRadius=UDim.new(1,0)

    local DL  = Lbl(SG,UDim2.new(0,530,0,26),UDim2.new(0.5,-265,0.5,22),"Distance: --",Color3.fromRGB(190,190,190),Enum.Font.Gotham,10)
    local WL  = Lbl(SG,UDim2.new(0,530,0,24),UDim2.new(0.5,-265,0.5,53),"Weapon: Melee",Color3.fromRGB(255,185,50),Enum.Font.Gotham,10)
    local KL  = Lbl(SG,UDim2.new(0,530,0,24),UDim2.new(0.5,-265,0.5,82),"💀 Kills: 0",Color3.fromRGB(255,110,110),Enum.Font.GothamBold,10)
    local SL  = Lbl(SG,UDim2.new(0,530,0,28),UDim2.new(0.5,-265,0.5,112),"",Color3.fromRGB(255,80,80),Enum.Font.GothamBold,10)
    local BLL = Lbl(SG,UDim2.new(0,530,0,22),UDim2.new(0.5,-265,0.5,144),"",Color3.fromRGB(150,150,150),Enum.Font.Gotham,10)
    local FRL = Lbl(SG,UDim2.new(0,530,0,20),UDim2.new(0.5,-265,0.5,169),"",Color3.fromRGB(170,255,140),Enum.Font.Gotham,10)

    local CenterEls={TF,KNL,Div,TL,HPL,HPBG,DL,WL,KL,SL,BLL,FRL}

    -- Toggle button
    local TB=Instance.new("ImageButton",SG)
    TB.Size=UDim2.new(0,64,0,64); TB.Position=UDim2.new(0,14,0,80)
    TB.BackgroundColor3=Color3.fromRGB(8,8,18); TB.BorderSizePixel=0; TB.ZIndex=30
    Instance.new("UICorner",TB).CornerRadius=UDim.new(1,0)
    local tbs=Instance.new("UIStroke",TB); tbs.Color=Color3.fromRGB(255,255,255); tbs.Thickness=2.5
    local tav=Instance.new("ImageLabel",TB)
    tav.Size=UDim2.new(1,-6,1,-6); tav.Position=UDim2.new(0,3,0,3); tav.BackgroundTransparency=1
    tav.Image="rbxthumb://type=AvatarHeadShot&id=16060333448&w=150&h=150"
    Instance.new("UICorner",tav).CornerRadius=UDim.new(1,0)
    local TBL=Instance.new("TextLabel",SG)
    TBL.Size=UDim2.new(0,90,0,16); TBL.Position=UDim2.new(0,2,0,146)
    TBL.BackgroundTransparency=1; TBL.Text="  Hide UI"
    TBL.TextColor3=Color3.fromRGB(200,200,200); TBL.Font=Enum.Font.Gotham
    TBL.TextSize=11; TBL.ZIndex=30
    TB.MouseButton1Click:Connect(function()
        S.UIVisible=not S.UIVisible
        for _,e in ipairs(CenterEls) do e.Visible=S.UIVisible end
        fbg.Visible=S.UIVisible; ovl.Visible=S.UIVisible
        TBL.Text=S.UIVisible and "  Hide UI" or "  Show UI"
    end)

    -- Skip button — [FIX] hop server 100% nếu hết người sau khi skip
    local SKB=Instance.new("TextButton",SG)
    SKB.Size=UDim2.new(0,128,0,38); SKB.Position=UDim2.new(1,-142,0,14)
    SKB.BackgroundColor3=Color3.fromRGB(255,255,255); SKB.TextColor3=Color3.fromRGB(0,0,0)
    SKB.Text="⏭  Skip"; SKB.Font=Enum.Font.GothamBold
    SKB.TextSize=14; SKB.BorderSizePixel=0; SKB.ZIndex=30
    Instance.new("UICorner",SKB).CornerRadius=UDim.new(0,8)
    SKB.MouseButton1Click:Connect(function()
        if S.Target then
            S.Blacklist[S.Target.UserId]=true; S.Target=nil
            StopSkills(); S.SkillThreads={}; S.LastWType=""
            local nxt=PickBestTarget(nil)
            if nxt then
                S.Target=nxt; S.TargetTimer=tick(); S.Status="hunting"
                task.spawn(function() Equip("Melee") end)
            else
                -- [FIX] Skip mà hết người → hop server 100% (bay lên trời)
                task.spawn(function()
                    local t0=tick()
                    while tick()-t0 < 1.5 do
                        task.wait(0.05)
                        local h=HRP(); if not h then break end
                        h.CFrame = h.CFrame + Vector3.new(0, 60, 0)
                    end
                    HopServer()
                end)
            end
        end
    end)

    -- Reset skip list
    local RB=Instance.new("TextButton",SG)
    RB.Size=UDim2.new(0,128,0,26); RB.Position=UDim2.new(1,-142,0,56)
    RB.BackgroundColor3=Color3.fromRGB(190,50,50); RB.TextColor3=Color3.fromRGB(255,255,255)
    RB.Text="Reset List"; RB.Font=Enum.Font.Gotham
    RB.TextSize=11; RB.BorderSizePixel=0; RB.ZIndex=30
    Instance.new("UICorner",RB).CornerRadius=UDim.new(0,6)
    RB.MouseButton1Click:Connect(function()
        S.Blacklist={}
        if S.Status=="hopping" then
            S.HopBusy=false; S.Status="hunting"
            local nxt=PickBestTarget(nil)
            if nxt then S.Target=nxt; S.TargetTimer=tick() end
        end
    end)

    -- UI Update loop
    RunService.RenderStepped:Connect(function()
        local tl=S.Target and math.max(0,C.ChaseTimeout-(tick()-S.TargetTimer)) or 0
        WL.Text  = ""..S.CurWeapon..(S.SkillActive and " ✦" or "")
        KL.Text  = string.format("Kills: %d  |  ⏱ %ds",S.KillCount,math.floor(tl))

        local bc=0; for _ in pairs(S.Blacklist) do bc=bc+1 end
        BLL.Text = bc>0 and ("Skipped: "..bc) or ""
        FRL.Text = FruitTxt

        -- Kill name flash 4s
        if S.LastKillName~="" then
            KNL.Text = tick()-S.KillNameT<4 and (" "..S.LastKillName) or ""
            if tick()-S.KillNameT>=4 then S.LastKillName="" end
        end

        -- Status
        local hopT=""
        if S.Status=="hopping" and S.HopTimer>0 then
            local el=tick()-S.HopTimer
            if el<5 then hopT=string.format(" %.1fs",5-el) end
        end
        if S.Status=="hopping" then
            SL.Text=" Hopping"..hopT; SL.TextColor3=Color3.fromRGB(255,200,50)
        elseif S.InSafeZone then
            SL.Text=" Recovering HP..."; SL.TextColor3=Color3.fromRGB(255,80,80)
        else SL.Text="" end

        -- Target info
        if Alive(S.Target) then
            local tc=S.Target.Character
            local th2=tc:FindFirstChild("Humanoid")
            local tr=tc:FindFirstChild("HumanoidRootPart")
            local myHRP=HRP()
            TL.Text=""..S.Target.Name
            if th2 and th2.MaxHealth>0 then
                local r=th2.Health/th2.MaxHealth
                HPL.Text=string.format("❤️ %d/%d  (%d%%)",
                    math.floor(th2.Health),math.floor(th2.MaxHealth),math.floor(r*100))
                HPB.Size=UDim2.new(math.clamp(r,0,1),0,1,0)
                HPB.BackgroundColor3=r>0.5 and Color3.fromRGB(80,255,120)
                    or r>0.25 and Color3.fromRGB(255,200,50) or Color3.fromRGB(255,50,50)
            end
            if tr and myHRP then
                DL.Text=""..math.floor((tr.Position-myHRP.Position).Magnitude).." studs"
            end
            HRL.Text=string.format(" Hub ( Bounty ) | %ds",math.floor(tl))
        else
            TL.Text=" Searching..."; HPL.Text="Health: --"
            DL.Text=" Distance: --"; HPB.Size=UDim2.new(0,0,1,0)
            HRL.Text=" Hub ( Bounty )"
        end
    end)
end

-- ══════════════════ RESPAWN ══════════════════
LP.CharacterAdded:Connect(function()
    task.wait(1.5); JoinTeam()
    S.Blacklist={}; S.Status="hunting"; S.HopBusy=false
    S.InSafeZone=false; S.AttackEnabled=true
    S.Flying=false; FlyVel=Vector3.zero; S.LastWType=""
end)

-- ══════════════════ DONE ══════════════════
print("[BountyHunter Pro v10] Ready | "..C.Team.." | Noclip ON | Attack 2x/s | Skill 0.1s")
pcall(function()
    StarterGui:SetCore("SendNotification",{
        Title="🏴‍☠️ Bounty Hunter Pro v10",
        Text="All systems GO | Fly fixed | Noclip ON | 2x Attack",
        Duration=5
    })
end)
