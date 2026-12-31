/// issue（いっすえ）のように、すべてかなとしても読める英単語（* は日本語の入力にも現れる語）
/// 自動生成のため、手で編集しない
enum EnglishWords {
    static func occurs(in typed: String) -> Bool {
        let t = Array(typed.utf8)
        guard t.count >= lengths.lowerBound else { return false }
        for i in 0...(t.count - lengths.lowerBound) {
            for n in lengths where i + n <= t.count { if words[t[i..<(i + n)]] != nil { return true } }
        }
        return false
    }

    /// main（「毎日」の途中）のように日本語の可能性があるか（一覧に無い語は nil）
    static func isDoubtful(_ typed: String) -> Bool? { words[Array(typed.utf8)[...]] }

    private static let words: [ArraySlice<UInt8>: Bool] = Dictionary(
        uniqueKeysWithValues: list.utf8.split(whereSeparator: { $0 == 0x20 || $0 == 0x0A }).map {
            let w = Array($0)
            let isDoubtful = w.last == UInt8(ascii: "*")
            return ((isDoubtful ? w.dropLast() : w[...]).map(\.self)[...], isDoubtful)
        })
    private static let lengths: ClosedRange<Int> = 3...words.keys.reduce(3) { max($0, $1.count) }
    private static let list = """
        aaron abba abema* about* above adidas adobe* adult aella aeon aero affine again* agent agile aging ahamo* ahead aibo* aile ailuropoda airalo alac
        aladdin alan alexa alexis alias alibaba alien alienware alive alla allan allen alli allied aloha alone along aluminium aluminum amazing ameba amiibo
        amoled among amusement analog anello ange angela angeles angelo animation animelo anne* annie* antenna anthem antique antivirus apac* apache apec
        apollo aqua aquarium aquos area around arrow asean asia* asian asic assault asset athena atomic attention auba* audi audio audition aujua aumo*
        authentic authorization automata automate automatic automation automobile automotive avalon avec aveda avenue average aviation avid awake* awesome
        axes axia axis azure* baila bali ballad ballet balloon band bang bank base* based basic bass* bathing beam bean* beans beat beau beaute been beet
        before begin beginning behind beige being believe bella belle bellezza below bemani beyond bike bilibili billabong billie billion bind bing biome
        bionic bios bittorrent boat bond bones bonus boogie book boolean boom* boot bose* boss bottom bound bouquet boutique boxing buddha budokan buffalo
        built bullet bulletin buono bureau business button buyee chain* challenge chang change changelog changes chaos chase chat* cheese chem chess chinese
        choo choose chorus daemon daiso dale dali dallas dangerous data* database datadog dave david davis ddos* dead debian debug debut* deen* default
        defense defi* define definition delete deli della delle deluxe demand dependabot depot desire dholic dialog dialogue diamond diana didi diego dies
        diet different diffusion diga dime* dimension dimm dine dining dino* dion disease dita diva dive divine diving division doda* does doing dojo* domain*
        dong doom* dove dubai duet dune dungeon dunk duolingo duration easeus ebook echo* echoes eddie edit edition edius elaine element eleven elisa elite
        eliza ella elle ellen ellis emaxis emit* emma emotet emotion ending eneos engagement engine engineering eniac environment epic episode eric esoteric
        ethereum eugene euro* europe european evaluation evangelion evans even evening event everyone evolution exam examination exec exile exilim exit exodus
        eyes failed failure fake fallen falling fallout fame fantasia fanza fashion fate favorite feat feature featured features featuring federation fedora
        feed feeling feet fellow female femme fendi ferragamo ferrari ferret fiat fiba fifa fifo figure fila file filed files filezilla fina* finale finc find
        fine fire firebase firewire fishing five fixture foam folio follow following foma font food foot forum* found foundation foxit fujitsu* fund funding
        funk fusion future gafa* gala galilei galileo galleria gaming gamma gang gaora garage* garageband gathering gauge gazoo geek gelato gemini gene
        generate generation generations generative generic genesis genius genuine getting ggeneration giant gigazine gigo* giii giovanni giuseppe give givi
        godiva goes going golang gong gonna gonzo good goose gorilla gothic guam guess guide gundam gyao gyazo halloween halo hand hang happiness harris
        harrison have hawaii hawaiian head* healing heat heaven heic helen hello here heritage heroes heroku hexa hidden hifi hive hoge* hole holic holland
        hollow hololens hololive home* homepage homepod homme hong honolulu hood hoodie hook hope horizon houdini hound housing huawei hugo hunt hunting iaas
        iaea ibook ichigojam ideapad ieee iittala ikea* illinois illusion ilok iluma image* imagine imaging imalu imessage imovie inac* indeed independent
        india indian indie indigo infinite info initiative inline inno* innovation input inred insee inside intelligent intuos invitation ipad ipados ipod
        ipoe iqos ireland issue issues italia italian itanium itunes iupac jada jade* james jane janne japan japanese japon jason java jaxa jean jeans jeita
        jenkins jesse jesus jins joan johann johannes joie join joined joint jonathan jones juan jude* jugem juju jules julia julian julie juliet julio julius
        june junk kaat* kali keen kent kenwood kenzo killing kind king kinto kintone kiss* kitchen kobe* kodi kong korean kyoto labi labo laboratories ladies
        lagoon lain lake lala land landing lane lang language languages lani lantis lanvin lapis late latin latitude latte laura lauren laurent lava lavie
        layout lazada lazarus lead leading league lean leave leaves leawo legend legion lego leilian lemino lemon lennon lenovo lens leon less lesson levi
        lewis lexus liberation liebe liella lien lies life lifebook lifetime like lilla lima lime limit limited limo linda line linea linemo linen lines link
        linkedin lino lint linting linus lion lions liquid lisa lite live livegalileo lives living llama load loading loewe log logging logic login logo logos
        logout lohas lolita london long look looking loom loose loppi lorenzo lose loss lotus louboutin loud louis louise lounge love lovelive loves lovin
        loving lovot low lua luana luggage luigi luis luke lukia lulu lumia lumiere luna lune lupin lupis luxe lyon magaseek magazine magic maid* main*
        maintain maison makefile making makuake male malloc mammut management manila mapping maquia marathon mariage marie marriage massage massive matching
        mate* matic matthew maven mavic maxi maxim maximum mean meat* media mediawiki medium meet meeting melissa mellow meme* memories mens mention menu
        message method metoo miami michelle midi* mila milan milano mile miles milet millennium million mind mineo minne mint minute minutes mirage misia
        miss* missile missing mission miumiu mixed mixi mixin miyavi mobi* mobile mode* modeling modified module modules mojang mojave mojo* molle moment
        monitoring mont mood* moomin moore morris mosaic moss* motion motorola mount mountain mountains mouse mova move movement movie movies moving mozilla
        muffin mule museum music nadia naked naming nand narrow nation nations native nature navi navigation nebula nedo need neet negative neogeo neovim neue
        nexon next nexus ngid* nicholas nikke* nintendo niziu* noaa noah noise* nomad* notebook nothing notion nova nuro nvidia oasis* oggi oled olive olivia
        ollama onenote onkyo online opac opec open* openai openapi openid opening opensea opensolaris opensuse operating operation operations oppo* opus*
        orange orient origin origins ottava outside owen paas paba padding padi page pages pagination paid* paint pale palette palo panasonic panic parabellum
        parade paradise paramount paravi paseli pass* passage passion patent patient patisserie pause pavilion peak penguin pentium period petit petite
        peugeot piaa pierre pierrot pilates pillow pilot pine ping pink pipeline pipi pique pirate pitapa pivot piwik pixus pizza pizzeria podium point pola
        polaris pole polo ponta popeye position positive potato povo powered pppoe pukiwiki puma punk qiita quad quake quantum queen queue quiet quik quot
        rabbit radeon radiko radio radius rage* rainbow random rank ranking rapid rating ratio rave raven read reading realize reason reasoning rebase* reboot
        reddit redis reebok reed refa refinement reggae reit* related relation relations relative relaxation relaxing release releases relic relife reload
        remake remote remove renault rendering renovate rent renta requiem require required requirement requires reset* resident resize resolution result
        retina reve revenge review revit revive revo revolut revolution revue riaa* ribbon ring riot* rising rizin* road robe robot* rogue roland role rolling
        romantic romeo rookie rookies room root rose* roselia rosetta ross rouge round route routing royale rule rules running runtime russia russian ryan*
        ryota saas safari safe saint sale sales salomon salon salonia salyu sand sankyo sanyo sass* satellite savage save seagate seamo sean seaside season
        seasons seat seed seek seesaa selenium selling send separate serato serialize series session sessions setting seven seventeen shadow shape shared*
        sharepoint sharing shazam sheet shein shinee* shining shipping shodo* shoe shoes shoot shooting shopping shore shure siam* sibelius sidem* sierra
        silent simulation simulink sing singapore singing sirius size* soho* sola solana solaris sole solid solitaire solo solution solutions something song
        sonic sonnet soon* sota* sound sserafim ssid* subagent sudo* sugizo summit sunrise suns sunset sunshine supabase suqqu suumo* tagged tale talent tales
        talon tang tank tape* taxi teac* teaching team* teen* teens telasa television telling terra terraria tethering texas text thaad thai thailand than
        thank that them theme then theo there these theta thing think thinking thomas those thousand thule tiara* tiget time* timeless timeout times timezone
        titanium todd toeic tohoku tokio tokyo* tokyu* tomatoes tomorrow topic torrent touring toxin toyolina tsutaya tube* tubemate turing ubuntu uefa uefi
        undefined unified union* unique unison* united univac unlimited used* using utorrent uuid* uuum vaio vale valentine valentino validate validation
        valorant valu value values vanilla vans vape variant various vault vega vegan vegas venture ventures ventus venus veoh* verilog verizon vesa vibe vida
        video videos view viii villa village vim vimeo vine vino vintage viola violet violin virus visa visio vision visit vison vita vite viva vivant vive
        vivi vivid vivienne vivo vixen vodafone vogue void volume voodoo voyage vue vuitton wait* waiting wales wallet wang wanima wanna want wanted waon*
        warren watson wave waves weapon wechat wedding week weekend wego were wide wife wifi wiiu wiki wikimedia wikipedia willem william willie wind window
        wine wing wink winning wins wipo wire wired wireless wise within without wolt women* womens wood wowow wwww wwwww wwwwww wwwwwww wwwwwwww wwwwwwwww
        wwwwwwwwww wwwwwwwwwww wwwwwwwwwwww wwwwwwwwwwwww wwwwwwwwwwwwww xamarin xebec xeon xiaomi xiii xubuntu xxio yahoo yang yeah yellow yeti yoasobi*
        yogibo young youtube yusuke zealand zeiss zenfone zeppelin zeta* zeus zine* zippo zod zoho zone zoom zozo
        """
}
