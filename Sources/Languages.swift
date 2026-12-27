import Foundation

/// What the app knows about each language besides English and Spanish. A
/// language that is missing here still works, with mixed examples.
struct Traits: Sendable {
    let name: String
    let dictionaries: [String]       // of the Mac, may be empty
    let letters: String              // words of one letter
    let marks: [Character: String]   // plain letter to letters with accents
    let keys: [[Character]]          // the usual keyboard
    let examples: [(String, String)] // typed, meant

    private init(_ name: String, _ dictionaries: String, letters: String = "", marks: String = "", rows: String = "qwertyuiop asdfghjkl zxcvbnm", _ examples: String) {
        self.name = name
        self.dictionaries = dictionaries.split(separator: " ").map(String.init)
        self.letters = letters
        self.marks = .init(uniqueKeysWithValues: marks.split(separator: " ").map { ($0.first!, String($0.dropFirst())) })
        keys = rows.split(separator: " ").map { Array($0) }
        self.examples = examples.split(separator: "\n").map { line in
            let halves = line.components(separatedBy: " => ")
            return (halves[0], halves.last!)
        }
    }

    private static let azerty = "azertyuiop qsdfghjklm wxcvbn", qwertz = "qwertzuiopü asdfghjklöä yxcvbnm"
    private static let nordic = "qwertyuiopå asdfghjklöä zxcvbnm", danish = "qwertyuiopå asdfghjklæø zxcvbnm"

    static func of(_ code: String) -> Traits? { all[code] }
    static var codes: [String] { Array(all.keys) }

    private static let all: [String: Traits] = [
        "fr": Traits("French", "fr", letters: "aàyô", marks: "aàâ eéèêë iîï oô uùûü cç", rows: azerty, """
            tu peux menvoyer la facutre du moi sdernier => tu peux m'envoyer la facture du mois dernier
            jsp mdr, on verra bien dmn => jsp mdr, on verra bien dmn
            Ou est lefichier du nouveau log o? => Où est le fichier du nouveau logo?
            c'est moi qui a dit ça a Priyanka, tkt => c'est moi qui a dit ça à Priyanka, tkt
            Lance git checkout -b fix/pyament et préviens Priyanka => Lance git checkout -b fix/pyament et préviens Priyanka
            il fuat trouver une meilleru facon de fiare ca, c'est tres lnet => il faut trouver une meilleure façon de faire ça, c'est très lent
            Ajoute notion et hubspot à la page => Ajoute notion et hubspot à la page
            """),
        "de": Traits("German", "de", marks: "aä oö uü", rows: qwertz, """
            kannst du mir ibtte die Rechnugn vom letzetn Monat schicken => kannst du mir bitte die Rechnung vom letzten Monat schicken
            kp ey, ich komm heut nich mehr rum => kp ey, ich komm heut nich mehr rum
            Wo sit die Dateif ür das neue Logo? => Wo ist die Datei für das neue Logo?
            wegen dem Regen hab ich Priyanka nix gesagt => wegen dem Regen hab ich Priyanka nix gesagt
            Mach git checkout -b fix/pyament und sag Priyanka bescheid => Mach git checkout -b fix/pyament und sag Priyanka bescheid
            wir brauhcen einen besseern Weg dafür, das its ecth langsam wnen ich veile Tabs offen habe => wir brauchen einen besseren Weg dafür, das ist echt langsam wenn ich viele Tabs offen habe
            Füg notion und hubspot auf der Seite hinzu => Füg notion und hubspot auf der Seite hinzu
            """),
        "pt": Traits("Portuguese", "pt_BR pt_PT", letters: "aeoàéó", marks: "aáâãà eéê ií oóôõ uú cç", """
            vc pode me madnar a fatura do mse passado => vc pode me mandar a fatura do mês passado
            kkkk blz mano, tmj => kkkk blz mano, tmj
            Ond eesta o arquvio do logo novo? => Onde está o arquivo do logo novo?
            a gente vamos falar com a Priyanka hj, pq ela n sabe => a gente vamos falar com a Priyanka hj, pq ela n sabe
            Roda git checkout -b fix/pyament e avisa a Priyanka => Roda git checkout -b fix/pyament e avisa a Priyanka
            precisamso de um jeito mlehor de fazer isso, esta muito letno e nao sei o qeu fazer => precisamos de um jeito melhor de fazer isso, está muito lento e não sei o que fazer
            Adiciona notion e hubspot na página => Adiciona notion e hubspot na página
            """),
        "it": Traits("Italian", "it", letters: "aeoièàòùì", marks: "aà eèé iì oò uù", """
            mi puoi madnare la fattrua del mese socrso => mi puoi mandare la fattura del mese scorso
            boh raga, cmq nn so se vengo => boh raga, cmq nn so se vengo
            Dov eè il file de lnuovo logo? => Dov'è il file del nuovo logo?
            a me mi piace, dillo a Priyanka => a me mi piace, dillo a Priyanka
            Fai git checkout -b fix/pyament e avvisa Priyanka => Fai git checkout -b fix/pyament e avvisa Priyanka
            ci serve un modo milgiore di farlo, e molto letno e non so perche => ci serve un modo migliore di farlo, è molto lento e non so perché
            Aggiungi notion e hubspot alla pagina => Aggiungi notion e hubspot alla pagina
            """),
        "nl": Traits("Dutch", "nl", letters: "u", marks: "eéëè iï oóö uü", """
            kun je me de factuur vna vorige mand sturen => kun je me de factuur van vorige maand sturen
            idd joh, ff wachten nog => idd joh, ff wachten nog
            Waa ris het bestnad voor het nieuwe logo? => Waar is het bestand voor het nieuwe logo?
            hun hebben Priyanka niks gezegd => hun hebben Priyanka niks gezegd
            Doe git checkout -b fix/pyament en zeg het tegen Priyanka => Doe git checkout -b fix/pyament en zeg het tegen Priyanka
            we hebbne een beteer manier nodig, dit is ehct traag alsi k veel tabs open heb => we hebben een betere manier nodig, dit is echt traag als ik veel tabs open heb
            Zet notion en hubspot op de pagina => Zet notion en hubspot op de pagina
            """),
        "pl": Traits("Polish", "pl", letters: "aiouwz", marks: "aą cć eę lł nń oó sś zżź", """
            mozesz mi wyslac faktrue z zeszłego miesiaca => możesz mi wysłać fakturę z zeszłego miesiąca
            spoko, nwm czy bd dzisiaj xd => spoko, nwm czy bd dzisiaj xd
            Gdzi ejest plik z nowym loog? => Gdzie jest plik z nowym logo?
            poszłem powiedzieć Priyance => poszłem powiedzieć Priyance
            Zrób git checkout -b fix/pyament i powiedz Priyance => Zrób git checkout -b fix/pyament i powiedz Priyance
            potrzebujmey lepszego spsoobu, to jets bardzo wolne i nie wiem dlaczgeo => potrzebujemy lepszego sposobu, to jest bardzo wolne i nie wiem dlaczego
            Dodaj notion i hubspot do strony => Dodaj notion i hubspot do strony
            """),
        "sv": Traits("Swedish", "sv", letters: "iåö", marks: "aåä oö eé", rows: nordic, """
            kan du skikca fakturan från förra månadne => kan du skicka fakturan från förra månaden
            asså nä, orkar inte idag lol => asså nä, orkar inte idag lol
            Va rär filen för den nya logotpyen? => Var är filen för den nya logotypen?
            dom sa inget till Priyanka => dom sa inget till Priyanka
            Kör git checkout -b fix/pyament och säg till Priyanka => Kör git checkout -b fix/pyament och säg till Priyanka
            vi behövre ett bättre sätt, det ä rväldigt långsamt nra jag har många flikar öppna => vi behöver ett bättre sätt, det är väldigt långsamt när jag har många flikar öppna
            Lägg till notion och hubspot på sidan => Lägg till notion och hubspot på sidan
            """),
        "da": Traits("Danish", "da", letters: "iåø", marks: "", rows: danish, """
            kan du sedne mig fakturaen fra sidtse måned => kan du sende mig fakturaen fra sidste måned
            nå ja, gider ik i dag lol => nå ja, gider ik i dag lol
            Hvo rer filen til det nye loog? => Hvor er filen til det nye logo?
            dem sagde ikke noget til Priyanka => dem sagde ikke noget til Priyanka
            Kør git checkout -b fix/pyament og sig det til Priyanka => Kør git checkout -b fix/pyament og sig det til Priyanka
            vi har brgu for en berde måde, det er megte langsomt når jeg ha rmange faner åbne => vi har brug for en bedre måde, det er meget langsomt når jeg har mange faner åbne
            Tilføj notion og hubspot til siden => Tilføj notion og hubspot til siden
            """),
        "nb": Traits("Norwegian", "nb nn", letters: "iåø", marks: "", rows: danish, """
            kan du sedne meg fakturaen fra forirge måned => kan du sende meg fakturaen fra forrige måned
            njaa, orker ikke i dag lol => njaa, orker ikke i dag lol
            Hvo rer filen til den nye logone? => Hvor er filen til den nye logoen?
            dem sa ikke noe til Priyanka => dem sa ikke noe til Priyanka
            Kjør git checkout -b fix/pyament og si det til Priyanka => Kjør git checkout -b fix/pyament og si det til Priyanka
            vi trnegre en berde måte, det er vledig tregt når jeg ha rmange faner åpne => vi trenger en bedre måte, det er veldig tregt når jeg har mange faner åpne
            Legg til notion og hubspot på siden => Legg til notion og hubspot på siden
            """),
        "ru": Traits("Russian", "ru", letters: "авикосуябж", rows: "йцукенгшщзхъ фывапролджэ ячсмитьбю", """
            можешь отпрваить мне счёт за прошылй месяц => можешь отправить мне счёт за прошлый месяц
            ну норм, хз приду ли седня => ну норм, хз приду ли седня
            Гд ефайл с новым логтоипом? => Где файл с новым логотипом?
            скажи Priyanka, что он не прийдет => скажи Priyanka, что он не прийдет
            Запусти git checkout -b fix/pyament и напиши Priyanka => Запусти git checkout -b fix/pyament и напиши Priyanka
            нам нужне способ полчуше, все оченьм едленно когад открыто много вкладок => нам нужен способ получше, все очень медленно когда открыто много вкладок
            Добавь notion и hubspot на страницу => Добавь notion и hubspot на страницу
            """),
        "uk": Traits("Ukrainian", "uk", letters: "взійоуяєб", rows: "йцукенгшщзхї фівапролджє ячсмитьбю", """
            можеш надісалти мені рахунок за мнулий місяць => можеш надіслати мені рахунок за минулий місяць
            та норм, хз чи прийду сьодні => та норм, хз чи прийду сьодні
            Д ефайл з новим логтоипом? => Де файл з новим логотипом?
            скажи Priyanka що він не прийде => скажи Priyanka що він не прийде
            Запусти git checkout -b fix/pyament і напиши Priyanka => Запусти git checkout -b fix/pyament і напиши Priyanka
            нам потрібне кращйи спосіб, все дужеп овільно коил відкрито багато вкладок => нам потрібен кращий спосіб, все дуже повільно коли відкрито багато вкладок
            Додай notion і hubspot на сторінку => Додай notion і hubspot на сторінку
            """),
        "tr": Traits("Turkish", "tr", letters: "o", marks: "cç gğ iı oö sş uü", """
            geçen ayın fatruasını banag önderir misin => geçen ayın faturasını bana gönderir misin
            ya bilmiyom kanka, bi bakarız => ya bilmiyom kanka, bi bakarız
            Yeni logonun dosyas ınerede? => Yeni logonun dosyası nerede?
            Priyankaya söyledim gelicek => Priyankaya söyledim gelicek
            git checkout -b fix/pyament çalıştır ve Priyankaya yaz => git checkout -b fix/pyament çalıştır ve Priyankaya yaz
            bunu yapmanın dahai yi bir yolu olmalı, cok yavas çalışıyro => bunu yapmanın daha iyi bir yolu olmalı, çok yavaş çalışıyor
            Sayfaya notion ve hubspot ekle => Sayfaya notion ve hubspot ekle
            """),
        "cs": Traits("Czech", "cs", letters: "aikosuvz", marks: "aá cč dď eéě ií nň oó rř sš tť uúů yý zž", rows: "qwertzuiop asdfghjkl yxcvbnm", """
            muzes mi poslat fakutru z minulého měsíec => můžeš mi poslat fakturu z minulého měsíce
            jj v poho, nwm jestli dneska dojdu => jj v poho, nwm jestli dneska dojdu
            Kd eje soubor s novým loegm? => Kde je soubor s novým logem?
            řekni Priyance že bysme přišli => řekni Priyance že bysme přišli
            Spusť git checkout -b fix/pyament a napiš Priyance => Spusť git checkout -b fix/pyament a napiš Priyance
            potrebujeme lepší zpsůob, je to hrozně pomaél a nevimp roč => potřebujeme lepší způsob, je to hrozně pomalé a nevím proč
            Přidej notion a hubspot na stránku => Přidej notion a hubspot na stránku
            """),
        "ro": Traits("Romanian", "ro", letters: "aeo", marks: "aăâ iî sș tț", """
            poti sa imi trimiit factura de luna trectuă => poți să îmi trimiți factura de luna trecută
            mno bn frate, vb mâine => mno bn frate, vb mâine
            Und eeste fișierul cu noul loog? => Unde este fișierul cu noul logo?
            zi-i la Priyanka că nu vin => zi-i la Priyanka că nu vin
            Rulează git checkout -b fix/pyament și scrie-i lui Priyanka => Rulează git checkout -b fix/pyament și scrie-i lui Priyanka
            ne trebiue o metodă mai bnuă, merge foarte încte si nu stiu de ce => ne trebuie o metodă mai bună, merge foarte încet și nu știu de ce
            Adaugă notion și hubspot pe pagină => Adaugă notion și hubspot pe pagină
            """),
        "hu": Traits("Hungarian", "hu", letters: "aeős", marks: "aá eé ií oóöő uúüű", rows: "qwertzuiop asdfghjkl yxcvbnm", """
            el tudnad küldeni a múlt haiv számlát => el tudnád küldeni a múlt havi számlát
            ja oké, nemtom megyek e ma => ja oké, nemtom megyek e ma
            Hol va naz új logó fájlaj? => Hol van az új logó fájlja?
            mondd meg Priyankának hogy nem jövök => mondd meg Priyankának hogy nem jövök
            Futtasd a git checkout -b fix/pyament parancsot és írj Priyankának => Futtasd a git checkout -b fix/pyament parancsot és írj Priyankának
            kellnee egy jobb módszer, ez nagyno lassú és enm tudom miért => kellene egy jobb módszer, ez nagyon lassú és nem tudom miért
            Add hozzá a notion és hubspot szót az oldalhoz => Add hozzá a notion és hubspot szót az oldalhoz
            """),
        "fi": Traits("Finnish", "fi", marks: "aä oö", rows: nordic, """
            voitko lähettää minulle viime kuun lasukn => voitko lähettää minulle viime kuun laskun
            joo ei jaksa tänää, nähää huomen => joo ei jaksa tänää, nähää huomen
            Miss äuuden logon tiedotso on? => Missä uuden logon tiedosto on?
            kerro Priyankalle et mä en tuu => kerro Priyankalle et mä en tuu
            Aja git checkout -b fix/pyament ja kerro Priyankalle => Aja git checkout -b fix/pyament ja kerro Priyankalle
            tarvitsemem paremman tavan, tämä on todlela hidas enkät iedä miksi => tarvitsemme paremman tavan, tämä on todella hidas enkä tiedä miksi
            Lisää notion ja hubspot sivulle => Lisää notion ja hubspot sivulle
            """),
        "el": Traits("Greek", "el", letters: "οηάή", marks: "αά εέ ηή ιί οό υύ ωώ", rows: "ςερτυθιοπ ασδφγηξκλ ζχψωβνμ", """
            μπορείς να μου στείλεις το τιμολγόιο του προηγούμεονυ μήνα => μπορείς να μου στείλεις το τιμολόγιο του προηγούμενου μήνα
            έλα μωρέ, δε ξέρω αν θα ρθω => έλα μωρέ, δε ξέρω αν θα ρθω
            Πο υείναι το αρχεοί για το νέο λογότυπο; => Πού είναι το αρχείο για το νέο λογότυπο;
            πες στην Priyanka οτι δεν μπορω => πες στην Priyanka ότι δεν μπορώ
            Τρέξε git checkout -b fix/pyament και γράψε στην Priyanka => Τρέξε git checkout -b fix/pyament και γράψε στην Priyanka
            χρειαζμόαστε έναν καλύτερο τρόοπ, είνια πολύ αργόκ αι δεν ξέρω γιατί => χρειαζόμαστε έναν καλύτερο τρόπο, είναι πολύ αργό και δεν ξέρω γιατί
            Πρόσθεσε notion και hubspot στη σελίδα => Πρόσθεσε notion και hubspot στη σελίδα
            """),
        "id": Traits("Indonesian", "id", """
            bisa kirimka nfaktur bulan llau ke saya => bisa kirimkan faktur bulan lalu ke saya
            wkwk gpp bro, gw gak dateng ya => wkwk gpp bro, gw gak dateng ya
            Di man afile untuk logo brau? => Di mana file untuk logo baru?
            bilang ke Priyanka klo aku gak bisa => bilang ke Priyanka klo aku gak bisa
            Jalankan git checkout -b fix/pyament lalu kabari Priyanka => Jalankan git checkout -b fix/pyament lalu kabari Priyanka
            kita btuuh cara yang lebih bakk, ini sangta lambat dan sayat idak tahu kenapa => kita butuh cara yang lebih baik, ini sangat lambat dan saya tidak tahu kenapa
            Tambahkan notion dan hubspot ke halaman => Tambahkan notion dan hubspot ke halaman
            """),
        "vi": Traits("Vietnamese", "vi", letters: "aeoiuyàáạảãèéẹẻẽìíịỉĩòóọỏõùúụủũừứựửữờớợởỡồốộổỗằắặẳẵầấậẩẫềếệểễ", """
            bạn gửi cho mình hóa đơn thnág trước nhé => bạn gửi cho mình hóa đơn tháng trước nhé
            ok ko sao đâu, mai gặp nha => ok ko sao đâu, mai gặp nha
            Tập tni logo mới ở dâu? => Tập tin logo mới ở đâu?
            nói với Priyanka là mình ko đến đc => nói với Priyanka là mình ko đến đc
            Chạy git checkout -b fix/pyament rồi báo Priyanka => Chạy git checkout -b fix/pyament rồi báo Priyanka
            chúng ta cầnn cách tốt hơn, cái này rất chậmm và mình khôgn biết tại sao => chúng ta cần cách tốt hơn, cái này rất chậm và mình không biết tại sao
            Thêm notion và hubspot vào trang => Thêm notion và hubspot vào trang
            """),
        "hr": Traits("Croatian", "", letters: "aiouskb", marks: "cčć sš zž", rows: "qwertzuiop asdfghjkl yxcvbnm", """
            mozes mi poslati račnu za prošli mjsec => možeš mi poslati račun za prošli mjesec
            ma dobro brate, neznam jel dolazim => ma dobro brate, neznam jel dolazim
            Gdj eje datoteka za novi loog? => Gdje je datoteka za novi logo?
            reci Priyanki da nemogu doći => reci Priyanki da nemogu doći
            Pokreni git checkout -b fix/pyament i javi Priyanki => Pokreni git checkout -b fix/pyament i javi Priyanki
            trebamo bojli način, ovo je jkao sporo i en znam zasto => trebamo bolji način, ovo je jako sporo i ne znam zašto
            Dodaj notion i hubspot na stranicu => Dodaj notion i hubspot na stranicu
            """),
        "ca": Traits("Catalan", "", letters: "aieoà", marks: "aà eéè ií oóò uú cç", """
            em pots evniar la factura del mse passat => em pots enviar la factura del mes passat
            jajaja val tio, ja vorem => jajaja val tio, ja vorem
            O nés el fitxer del nou loog? => On és el fitxer del nou logo?
            digali a la Priyanka que no vinc => digali a la Priyanka que no vinc
            Fes git checkout -b fix/pyament i avisa la Priyanka => Fes git checkout -b fix/pyament i avisa la Priyanka
            necessitme una manera millro, aixo va molt lent i no se per qeu => necessitem una manera millor, això va molt lent i no sé per què
            Afegeix notion i hubspot a la pàgina => Afegeix notion i hubspot a la pàgina
            """),
    ]

    /// For every other language, one of each kind.
    static let mixed: [(String, String)] = ["fr", "de", "pt", "pl", "ru", "tr"].enumerated().map { all[$1]!.examples[[0, 1, 5, 0, 5, 4][$0]] }
}

