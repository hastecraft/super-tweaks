-- Register installed media by reference; font/texture files stay with their owners.
local ADDON, ns = ...
function ns.RegisterMedia()
    local LSM = LibStub("LibSharedMedia-3.0")
    LSM:Register("statusbar", "Solid", [[Interface\Buttons\WHITE8X8]])
    LSM:Register("sound", "Lightsaber", [[Interface\AddOns\HastesSuperTweaks\Sounds\Lightsaber.ogg]])
    LSM:Register("sound", "Enemy: Radar Ping", [[Interface\AddOns\HastesSuperTweaks\Sounds\EnemyDetected.ogg]])
    LSM:Register("sound", "Enemy: Stealth", [[Interface\AddOns\HastesSuperTweaks\Sounds\EnemyStealth.ogg]])
    LSM:Register("sound", "Enemy: Kill on Sight", [[Interface\AddOns\HastesSuperTweaks\Sounds\EnemyKOS.ogg]])
    LSM:Register("sound", "Enemy: Group", [[Interface\AddOns\HastesSuperTweaks\Sounds\EnemyCrowd.ogg]])
    if ns.AddOnLoaded("EllesmereUI") then
        -- That addon's own name-to-file map, which follows its renames: a file name of ours is only the fallback,
        -- for a copy of it too old to publish one. A file that isn't there is registered all the same: the error
        -- comes later, when something draws text with a font the game couldn't load.
        local euiFiles = EllesmereUI and EllesmereUI.FONT_FILES
        local function register(kind, directory, entries)
            local prefix = [[Interface\AddOns\EllesmereUI\media\]] .. directory .. [[\]]
            for _, entry in ipairs(entries) do
                local file = (kind == "font" and euiFiles and entry[3] and euiFiles[entry[3]]) or entry[2]
                LSM:Register(kind, "EUI: " .. entry[1], prefix .. file)
            end
        end
        -- The names are the ones a player may already have saved; that addon renamed several of the files under them,
        -- so the name stays and the file follows. The third entry is its own name for the same font.
        register("font", "fonts", {
            { "Arial Bold", "EUI Grotesk Bold.ttf", "Arial Bold" },
            { "Arial Narrow", "Arial Narrow.ttf", "Arial Narrow" },
            { "Avant Garde Naowh", "EUI Geometric.ttf", "Avant Garde" },
            { "Barlow Condensed", "Barlow Condensed.ttf" },
            { "Changa", "Changa.ttf", "Changa" },
            { "Cinzel Decorative", "Cinzel Decorative.ttf", "Cinzel Decorative" },
            { "Exo", "Exo.otf", "Exo" },
            { "Expressway Bold", "EUI Highway Black.ttf", "Expressway Bold" },
            { "Expressway Caps", "EUI Highway Caps.ttf", "Expressway CAPS" },
            { "Expressway", "EUI Highway.ttf", "Expressway" },
            { "Firasans Bold", "FiraSans Bold.ttf", "Fira Sans Bold" },
            { "Firasans Light", "FiraSans Light.ttf", "Fira Sans Light" },
            { "Firasans Medium", "FiraSans Medium.ttf", "Fira Sans Medium" },
            { "Future X Black", "EUI Geometric Black.ttf", "Future X Black" },
            { "Gotham Narrow Ultra", "EUI Narrow Heavy.ttf", "Gotham Narrow Ultra" },
            { "Gotham Narrow", "EUI Narrow Sans.ttf", "Gotham Narrow" },
            { "Homespun", "Homespun.ttf", "Homespun" },
            { "Hwt Artz", "EUI Poster Caps.ttf", "HWT Artz" },
            { "Kmt Kimberley", "EUI Rounded Block.ttf", "KMT Kimberley" },
            { "Kmt Ninja Naruto", "KMT Ninja Naruto.ttf", "KMT Ninja Naruto" },
            { "Poppins", "Poppins.ttf", "Poppins" },
            { "Russo One", "Russo One.ttf", "Russo One" },
            { "Ubuntu", "Ubuntu.ttf", "Ubuntu" },
        })
        register("statusbar", "textures", {
            { "Atrocity", "atrocity.tga" },
            { "Beautiful", "beautiful.tga" },
            { "Blank", "blank.tga" },
            { "Blinkii-Diamonds", "blinkii-diamonds.tga" },
            { "Divide", "divide.tga" },
            { "Fade-Right", "fade-right.tga" },
            { "Fade", "fade.tga" },
            { "Glass", "glass.tga" },
            { "Gradient-Bt", "gradient-bt.tga" },
            { "Gradient-Light", "gradient-light.tga" },
            { "Gradient-Lr", "gradient-lr.tga" },
            { "Gradient-Rl", "gradient-rl.tga" },
            { "Gradient-Sharp", "gradient-sharp.tga" },
            { "Gradient-Tb", "gradient-tb.tga" },
            { "Kringel-Window", "kringel-window.tga" },
            { "Matte", "matte.tga" },
            { "Melli", "melli.tga" },
            { "Plating", "plating.tga" },
            { "Sheer", "sheer.tga" },
            { "Soft-Line", "soft-line.tga" },
            { "Thin-Line-Bottom", "thin-line-bottom.tga" },
            { "Thin-Line-Top", "thin-line-top.tga" },
        })
    end
end
