# SoilScope - Soil-Plant-Atmosphere Simulator

[![Tests & Web CI](https://img.shields.io/github/actions/workflow/status/outobecca/soilscope-public/deploy_web.yml?branch=master&label=Tests%20%26%20Web%20CI&logo=githubactions&logoColor=white)](https://github.com/outobecca/soilscope-public/actions/workflows/deploy_web.yml)
[![PR Quality Gate](https://img.shields.io/github/actions/workflow/status/outobecca/soilscope-public/pr_quality.yml?label=PR%20Quality%20Gate&logo=githubactions&logoColor=white)](https://github.com/outobecca/soilscope-public/actions/workflows/pr_quality.yml)
[![Android Release APK](https://img.shields.io/github/actions/workflow/status/outobecca/soilscope-public/release_android.yml?label=Android%20APK&logo=android&logoColor=white)](https://github.com/outobecca/soilscope-public/actions/workflows/release_android.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE.md)

[![Top Language](https://img.shields.io/github/languages/top/outobecca/soilscope-public?logo=dart&logoColor=white)](https://github.com/outobecca/soilscope-public)
[![Dart](https://img.shields.io/badge/Dart-3.11%2B-0175C2?logo=dart&logoColor=white)](https://dart.dev)
[![Flutter](https://img.shields.io/badge/Flutter-Web%20%7C%20Android%20%7C%20iOS-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Python Tooling](https://img.shields.io/badge/Python-Tooling-3776AB?logo=python&logoColor=white)](tool/)
[![UI Languages](https://img.shields.io/badge/UI-English%20%7C%20Suomi-4CAF50)](lib/l10n/)

> **In English:** SoilScope is a scientifically grounded soil–plant–atmosphere
> continuum (SPAC) simulator that combines gamified learning with computational
> ecophysiology. It was built as a horticulture thesis project using agentic
> coding, runs on Flutter (web, Android, iOS), and ships in English and Finnish.
> See [AUDIT.md](AUDIT.md) and the iteration reports in [docs/](docs/) for the
> engineering audits, stabilization milestones, and scientific validation roadmap.

[![Sponsor outobecca on GitHub](https://img.shields.io/badge/Sponsor-GitHub%20Sponsors-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/outobecca)  
**Support SoilScope:** SoilScope is an independent, MIT-licensed open-source project. If you find it valuable for teaching, research, or your own work, you can support ongoing development and scientific validation via [GitHub Sponsors](https://github.com/sponsors/outobecca).

SoilScope on tieteellisesti tarkka maaperä-kasvi-ilmakehä-jatkumon (SPAC) simulaattori, joka yhdistää pelillistetyn oppimisen ja laskennallisen ekofysiologian. Sovellus on kehitetty osana puutarhatalouden hortonomin (AMK) opinnäytetyötä, Agentic Coding-menetelmin.

---

## 📸 Kuvakaappauksia

### Skenaariovalikko ja omat skenaariot
![Skenaariovalikko](docs/screenshots/01_scenario_selection.png)

### Simulaation päänäkymä (SPAC-jatkumo ja kenttämittarit)
![Simulaation päänäkymä](docs/screenshots/02_simulation_main.png)

### Nanovision-mikroskooppi (Ritsosfääri 600x) ja tarkastelupaneeli
![Nanovision-mikroskooppi](docs/screenshots/03_nanovision_microscope.png)

---

## 🚀 Käynnistys

```bash
# Kloonaa repositorio
git clone https://github.com/outobecca/soilscope-public.git
cd soilscope-public

# Asenna riippuvuudet
flutter pub get

# Generoi Freezed-koodi
dart run build_runner build --delete-conflicting-outputs

# Käynnistä sovellus
flutter run
```

---

## 💖 Tuki ja kehitys

SoilScope on avoimen lähdekoodin (MIT) tieteellinen ja opetuksellinen simulaattori, jota kehitetään itsenäisesti ilman kaupallista rahoitusta. Jos hyödyt koodista opetuksessa, tutkimuksessa tai omissa projekteissasi, voit tukea jatkokehitystä ja ylläpitoa GitHub Sponsorsin kautta:

[![Sponsor outobecca on GitHub](https://img.shields.io/badge/Sponsor-GitHub%20Sponsors-ea4aaa?logo=githubsponsors&logoColor=white)](https://github.com/sponsors/outobecca)

- **Rahallinen tuki:** [Tue SoilScopen kehitystä GitHub Sponsorsissa](https://github.com/sponsors/outobecca) – auttaa kattamaan kehitystyötä, tieteellistä validointia ja tulevaa Go-taustajärjestelmän toteutusta.
- **Muut tavat tukea:** Anna projektille tähti (⭐ Star) GitHubissa, raportoi havainnoista ja bugeista [Issues](https://github.com/outobecca/soilscope-public/issues)-osiossa tai osallistu koodin, dokumentaation ja kenttävalidointiaineiston kehittämiseen Pull Requesteilla.

---

## ✅ Toteutetut Ominaisuudet

### 🌊 Hydrologia & Fysiikka
- **1D Richards-yhtälö** numeerisella ratkaisijalla
- **Van Genuchten-Mualem** maahydrauliikka
- **Hystereesi** (kuivatus/kostutus)
- **Bypass Flow** dynaamisesti kytkettyjen lierojen makrohuokosten kautta
- **Kapillaarinen nousu** kuivumisnäkymässä
- **Dynaaminen auringonsäteily**: Kytketty fotosynteesiin reaaliaikaisella PAR-muunnoksella (W/m² → µmol m⁻² s⁻¹)

### 🌱 Kasvin Fysiologia (SPAC)
- **Farquhar-von Caemmerer-Berry (FvCB)** C3-fotosynteesimalli
- **Tardieu ilmarakomalli** stomataaliselle konduktanssille
- **Jarvis kompensoiva vedenotto** - kuivat kerrokset kompensoivat
- **C-ROOT** dynaaminen juuriarkkitehtuuri gravotropismilla (pääjuuret kasvavat pystysuoraan alaspäin)
- **Synkronoitu usean kasvin SPAC-jatkumo**: Animaatiot ja ratkaisijat tukevat useita kasveja samanaikaisesti, versot ja juuret on ankkuroitu täsmälleen samaan pisteeseen.
- **Hiilen hallinta (POM/MAOM)**: Dynaaminen labiilin ja stabiilin hiilen säätely, Rhizosphere Priming Effect -ketjun aktivointi ja hiukkasfysiikan Q10-vaste.
- **Dynaaminen virtausseuranta**: ravinteet ja vesi hakeutuvat todellisiin juurenpäihin

### 🧪 Biogeokemia
- **Rhizosphere Priming Effect**: juurieritteet aktivoivat mikrobit kausaalisessa ketjussa
- **TEA Redox-tikapuut**: O₂ → NO₃⁻ → MnO₂ → Fe(III) → SO₄²⁻ → CH₄
- **Tieteellinen Redox-kalibrointi**: Päivitetyt kynnysarvot `chemistry_solver.dart`:ssa ja Nernst-yhtälön laskenta
- **Michaelis-Menten entsyymikinetiikka** (urease, phosphatase, cellulase, protease)
- **Mykorritsasymbioosi** dynaaminen verkosto ja C-P-N vaihto
- **Energiatehokas Kemotaksis (Vähimmän Energian Periaate)**: Kaikki organismit (juuret, sienirihmastot ja mikrobit) hakeutuvat resursseihin energiatehokkaasti (Fickin laki & Cost-Benefit).
- **Symbioottinen Louhinta**: Orgaanisen fosforin ja typen muokkaus liukoiseksi Michaelis-Menten -kinetiikalla.
- **C/N Immobilisaatio**: Mikrobit sitovat typpeä, kun C/N-suhde > 25.
- **Tillage-muokkaushäiriöt**: Maan muokkaus rikkoo sienirihmastoverkoston (80% vähennys).
- **POM/MAOM hiilimalli** (Microbial Carbon Pump)
- **Typen kierto** (DNDC): nitrifikaatio, denitrifikaatio, immobilisaatio "morphing"-animaatioilla
- **Sähköstaattinen fysiikka**: Coulombin laki ohjaa ionien hakeutumista varautuneille pinnoille

### 🎮 Interaktiivinen Hallintapaneeli & Digital Twin
- **Eristetty HUD-kerros (Viewport)**: Kamerasta riippumaton kiinteä käyttöliittymäkerros. Yhdistetyt `LayerHUDPanel` -blokit oikeassa reunassa ja `SoilTextureTriangle` -säätimet vasemmassa reunassa dynaamisella pystysuuntaisella asettelulla.
- **Nanovision HUD (Mikroskooppi & Solutason Analyysi)**: Kelluva, moderni lasimorfinen ohjainpaneeli ja syventävä 2D-solutason tarkastelu 7 eri biofysikaaliselle kohteelle:
  - **Lehti (400x)**: Ilmaraot, fotosynteesin reaktioyhtälö ($6\text{ CO}_2 + 6\text{ H}_2\text{O} \to \text{C}_6\text{H}_{12}\text{O}_6 + 6\text{ O}_2$), turgor-paine ja transpiraatio.
  - **Varsi (200x)**: Johtosolukko (ksyleemi/floeemi) ja veden aksiaalivirtauksen kaava ($J_v = L_p \cdot (\Delta\Psi_p - \sigma\Delta\Psi_s)$).
  - **Kärkimeristeemi (800x)**: Kasvupisteen solunjakautuminen ($d(\text{Cell})/dt = \mu \cdot N \cdot P$), lehdenaiheet (primordia) ja kantasolut.
  - **Juuri (400x)**: Juuren poikkileikkaus, soluseinät, Casparyn vyö ja veden imugradientti.
  - **Ritsosfääri (600x)**: Juurieritteet, mikrobiston aktivaatio ($C_{\text{exudate}} \to \text{Biomassa} + \text{Entsyymit}$), pH ja redokstila.
  - **Mikrobi (1200x)**: Soluhengityksen yhtälö, lämpötilariippuvuus (Q10) ja ATP-metabolia.
  - **Maan rakenne (250x)**: Murenarakenne, aggregaattien stabiliteetti, savilamellit ja huokoisuus.
- **Interaktiivinen Alkuaineiden Valinta & Jaksollinen Järjestelmä**:
  - Responsiivinen jaksollisen järjestelmän popup-modaali (`ElementSelectionModal`), joka toimii kaikilla näyttökoilla myös mobiilissa.
  - Pikaohjaimet tärkeimmille ravinteille (N, P, K, Ca, Mg, S, C, O, Fe) CPK-standardivärein.
  - Yhtenäinen opettavainen infokortti (`HoverTooltip`), joka esittää valitun alkuaineen biologisen roolin, ionimuodot ja puutosoireet.
- **3-Kerroksinen UI**: visualisointi keskittyy biologisesti aktiiviseen pintamaahan (Top 50cm).
- **Atmosfäärin ohjaus**: Kaasunvaihdon ($CO_2$, $H_2O$) dynaamiset animaatiot synkronoitu kunkin kasvin lehvästön sijaintiin.
- **Tieteelliset kaaviot**: Mollier-diagrammi ja PAR-näkymä Control Panelissa tarkempaan atmosfäärin analyysiin.
- **Puhdas visuaalisuus**: teksti on poistettu animaatiosta ja korvattu tieteellisillä symboleilla ja CPK-standardeilla.
- **Isolate-pohjainen fysiikka (30 FPS)**: tuhansien hiukkasten dynaaminen laskenta on optimoitu tasaiseen 30 FPS tahtiin.
- **LOD (Level of Detail)**: hiukkasrenderöinti skaalautuu zoom-tason mukaan suorituskyvyn varmistamiseksi.
- **Full-Screen Immersive Digital Twin**: Simulaatio täyttää nyt koko ruudun dynaamisesti säätyvällä horisontilla ja ilmakehällä, poistaen aiemman "laatikkomaisen" rajoitteen.
- **Flutter Overlay Inspector**: Korkean fideliteetin bioväylätietojen tarkastelu on toteutettu dynaamisena Flutter-kerroksena, joka mahdollistaa lasimaisen (glassmorphism) käyttöliittymän ja paremman luettavuuden.
- **SPAC-kausaalisuusnuolet**: Kaasunvaihdon ja veden virtauksen animaatiot sisältävät nyt suuntanuolet ja reaaliaikaisen voimakkuussäädön, jotka visualisoivat biovirtauksia.
- **Natiivit Pikatoiminnot (Quick Actions)**: Responsiiviset Flutter-ohjaimet kattavilla, esteettömillä kosketusalueilla ja oikein sijoittuvilla työkaluvihjeillä (tooltips).
- **Typenkierron havainnointitila**: Mahdollistaa N-yhdisteiden ($NH_4^+$, $NO_3^-$) korostamisen ja muiden himmentämisen `FlutterQuickActions`-paneelista.
- **Tilan tallennus & Toisto**: Integroitu `SharedPreferences`-pohjainen tilan tallennus ja aikajanan toistonäppäimet.
- **Dynaaminen Skenaarioeditori (Scenario Builder)**: Luo omia skenaarioita säätämällä maalajeja, alkukosteutta ja viljelysuunnitelmia (lannoitus, kastelu, muokkaus).


### 🧮 Logic Lab - Visuaalinen biofysiikan editori
- **Node-pohjainen graafieditori** tieteellisten kaavojen tarkasteluun ja dynaamiseen testaamiseen.
- **Tuetut funktiot ja matemaattinen pohja:**
  - **Q10 (Lämpötilakerroin):** $f(T) = Q_{10}^{((T - 20) / 10)}$
  - **Michaelis-Menten (Entsyymikinetiikka):** $v = V_{max} \cdot \frac{[S]}{(K_m + [S])}$
  - **van Genuchten (Vedenpidätys):** $\theta(h) = \theta_r + \frac{\theta_s - \theta_r}{[1 + |\alpha h|^n]^m}$
  - **Farquhar-von Caemmerer-Berry (FvCB):** $A_c = V_{cmax} \cdot \frac{C_i - \Gamma^*}{C_i + K_c(1 + O/K_o)}$
  - **Nernst-yhtälö (Redox):** $pe = pe_0 - \frac{1}{n} \cdot \log_{10}\frac{[red]}{[ox]}$
  - **Chemotaxis (Fickin laki):** $J = -D \cdot \frac{C_2 - C_1}{dx}$
  - **Cost-Benefit (Vähimmän energian periaate):** $A = \frac{C}{D + P}$
- **Live-evaluointi** simulaatiodatalla.
- **UX-parannukset**: Työkaluvihjeet (Tooltips) ja reaaliaikainen yksiköiden muotoilu solmuille.

### 🔬 Validointi & Diagnostiikka
- **Tilastolliset metriikat**: RMSE, NSE, R², MAE.
- **Reference Check -välilehti**: havainnollistavan kuvion vertailu (RMSE, NSE, R²). Nykyinen referenssi on mallin tuottama synteettinen kuvio, ei mitattua kenttädataa; mitatun datan pudotusohje on tiedostossa [docs/validation/README.md](docs/validation/README.md).
- **Automatisoitu referenssikynnys** `test/validation/`-hakemistossa: NSE/RMSE-assertiot pysäyttävät solverin regressiot. Täysi testisarja kattaa biofysiikan solverit, mikroskooppiohjaimet ja käyttöliittymän.
- **Kehitysmalli ja iteraatiodokumentaatio**: sovelluksen vakauttamisen ja käytettävyyden parantamisen iteraatiot on dokumentoitu [`docs/`](docs/)-kansiossa (ks. alla) sekä Wiki-oppaassa [wiki/Open-Development-and-Free-Tooling.md](wiki/Open-Development-and-Free-Tooling.md).

---

## 📚 Kehitysiteraatiot ja tutkimusdokumentaatio

SoilScopea on kehitetty ja saatettu käytännössä toimivaksi, tieteellisesti johdonmukaiseksi simulaattoriksi vaiheittaisten auditointi- ja korjausiteraatioiden avulla. Keskeiset iteraatiot on dokumentoitu [`docs/`](docs/)-hakemistoon:

1. **[Tutkimusdokumentti: Freebuff-kehitysympäristö ja SoilScope-jatkokehitys (PDF)](docs/Tutkimusdokumentti_%20Freebuff-kehitysymp%C3%A4rist%C3%B6%20ja%20SoilScope-jatkokehitys.pdf)** *(syksy 2026)*
   - Arvioi maksuttoman Freebuff-kehitysympäristön käyttöä SoilScopen jatkokehityksessä ja dokumentoi 6-vaiheisen vakautusiteraation: simulaatiopinnan ja elinkaaren korjaukset, ydintyönkulut ja datavirrat, kosketus- ja kanvaskäytettävyys, renderöinnin tehokkuus ja profilointi, keskitetty mallikonfiguraatio ja sormenjälkiseuranta (`ModelConfig` / `ModelParameterSet`) sekä säilyvyys- ja herkkyysvalidointi deterministisen julkaisuportin (`tool/release_check.sh`) osana.
2. **[Iteraatiodokumentti: SoilScope-simulaation vakautus ja UX-parannukset – Antigravity, Gemini Neo & Carbo (PDF)](docs/Iteraatiodokumentti_%20SoilScope-simulaation%20vakautus%20ja%20UX-parannukset%20%28Antigravity%2C%20Gemini%20Neo%20%26%20Carbo%29.pdf)** *(marraskuu 2026)*
   - Dokumentoi jatkokehitysiteraation, jossa simulaatiomoottori ja käyttöliittymä yhtenäistettiin käyttökelpoiseen tilaan: maaperän, kasvin, mykorritsan, redox-kemian ja pisteytyksen tieteelliset ja massatasekorjaukset, HUD-mittareiden, Logic Labin ja Flame-animaatioiden kytkeminen live-tilaan, päivänvalon/PAR-lähtötilan ja verson visualisoinnin vakautus, mobiilin Nanovision-käytettävyys, Skenaarioeditorin uudistus, tutoriaalin ja korostusopastuksen kohdistaminen todellisiin säätimiin sekä lokalisointi- ja CI-työkalut (`tool/gen_l10n.py`).

### Muu tekninen dokumentaatio
- **[AUDIT.md](AUDIT.md)** — Koodikannan auditointi, havaitut puutteet ja vaiheistettu korjaussuunnitelma
- **[EFFICIENCY_REVIEW.md](EFFICIENCY_REVIEW.md)** & **[PERFORMANCE.md](PERFORMANCE.md)** — Renderöinti- ja laskentatehokkuuden katsaus sekä suorituskykyprofilointi
- **[MODULE_MAP.md](MODULE_MAP.md)** — Moduulirakenne ja arkkitehtuurikartta
- **[docs/validation/README.md](docs/validation/README.md)** — Validointiprotokolla ja ohje mitatun kenttädatan liittämiseen
- **[wiki/Open-Development-and-Free-Tooling.md](wiki/Open-Development-and-Free-Tooling.md)** — Tiivistetty työnkulkuopas avoimeen kehitykseen ilmaisilla tekoälytyökaluilla

---
## Hankkeen tila: Minimum Debatable Product (MDP)

Soilscope (MFCKT-arkkitehtuuri) on tällä hetkellä **Minimum Debatable Product (MDP)** -vaiheessa. Koska hanke on kehittynyt osana konstruktiivista tutkimusta (Constructive Research Approach), tavoitteena ei ole julkaista suljettua, "valmista" kaupallista tuotetta, vaan tarjota yhteinen, interaktiivinen alusta (Common Ground) maaperätieteilijöiden, kasvifysiologien ja ohjelmistokehittäjien väliselle tieteelliselle debatille. 

Olemme tarkoituksella rajanneet simulaation ensimmäisen julkaisun ydinominaisuudet kapeiksi, jotta voimme validoida perustan ennen monimutkaisuuden lisäämistä.

### MVP-ydin: Typen kierto ja SPAC-jatkumo
Tällä hetkellä simulaatiomoottorin ehdoton painopiste on typen kierrossa osana SPAC-jatkumoa (Soil-Plant-Atmosphere Continuum). Moottori mallintaa dynaamisesti orgaanisen aineksen mineralisaatiota, C:N-suhteeseen perustuvaa immobilisaatiota sekä kasvin juuriston kemotaksista ja ravinteiden massavirtaa. Muut ekosysteemin muuttujat (kuten laajemmat ilmakehän kaasujen vaihdot) on toistaiseksi vaimennettu tai yksinkertaistettu, jotta typenkierron visuaalinen ja matemaattinen validointi voidaan suorittaa häiriöttömästi.

### Arkkitehtuurin tulevaisuus: Dart-käyttöliittymästä Go-taustajärjestelmään
Tällä hetkellä simulaatio on rakennettu puhtaasti Dartilla, hyödyntäen Flame-fysiikkamoottoria visualisointiin ja Riverpodia tilanhallintaan. Tämä mahdollistaa äärimmäisen responsiivisen käyttöliittymän selaimessa ja mobiilissa. 

**Tulevaisuuden tiekartta:** Kun mikrobipopulaatioiden ja biokemiallisten yhtälöiden kompleksisuus kasvaa, Riverpodin laskentakapasiteetti selaimessa tulee vastaan. Seuraavan vaiheen arkkitehtuurissa raskaampi biogeokemiallinen ratkaisija (biophysical solver) ja massadatan prosessointi on tarkoitus siirtää korkean suorituskyvyn **Go-kielellä** kirjoitetulle taustajärjestelmälle. Tällöin Dart/Flame-frontend jää puhtaasti kevyeksi visualisointikerrokseksi ("dumb visualizer"), joka lukee tilapäivityksiä Go-moottorilta. Etsimme aktiivisesti yhteistyökumppaneita tämän rajapinnan suunnitteluun.

### 🐛 Tiedossa olevat rajoitteet ja tieteelliset haasteet (Known Issues)
Seuraavat osa-alueet vaativat vielä tutkimuksellista validointia ja kooditason kontribuutioita:

* **pH:n dynaaminen palaute:** `MicrobialEnzymesSolver` huomioi jo pH-optimit entsyymiaktiivisuudessa, mutta maaperän pH:n dynaaminen puskurointi ja nitrifikaation/juurieritteiden aiheuttama takaisinkytkentä maaperän happamuuteen on toistaiseksi yksinkertaistettu.
* **Visuaaliset rajoitteet vs. Biologinen todellisuus:** Suorituskykysyistä (vältääksemme Flame-moottorin GC-kuormitusta ja renderöinnin hidastumista) mikrobiklustereiden ja ravinnehiukkasten maksimimäärät on tällä hetkellä kovakoodattu. Tämä abstrahoi visuaalisesti biomassan todellisen mittakaavan.
* **Denitrifikaation reunaehdot:** Veden kyllästämän huokostilavuuden (WFPS) kynnysarvot ja niiden suora korrelaatio typen kaasumaiseen hävikkiin ($N_2$, $N_2O$) vaativat hienosäätöä asiantuntijoiden datasettien pohjalta.
* **Kosteusprofiili ja kapillaarisuus:** Maaperän kosteutta mallinnetaan 1D-kerrosprofiilina ja kapillaarinen nousu visualisoidaan kuivumisnäkymässä, mutta hienojakoisten savimaiden tarkka hystereesi- ja kapillaaridynamiikka vaatii vielä jatkokalibrointia kenttäaineistolla.
* **Validointiaineisto:** Mukana ei ole mitattua kenttädataa. Tarkkuusportti on toistaiseksi illustratiivinen regressiotarkistus, ei näyttö kenttätarkkuudesta. Mitatun aineiston pudotusohje on tiedostossa [`docs/validation/README.md`](docs/validation/README.md).

Otamme mielellämme vastaan Pull Requesteja – koskivat ne sitten Dart-koodin optimointia tai fysiologisten kaavojen korjaamista!

---

## 📄 Lisenssi

Tämä projekti on lisensoitu avoimen lähdekoodin **MIT** -lisenssillä.

Katso täydet ehdot tiedostosta [LICENSE.md](LICENSE.md).

### Käytetyt kirjastot ja niiden lisenssit

| Kirjasto | Käyttötarkoitus | Lisenssi |
| :--- | :--- | :--- |
| **Flutter SDK** | Käyttöliittymäkehys | BSD-3-Clause |
| **material_ui / cupertino_ui** | Flutter 3.50+ erilliset UI-komponenttikirjastot | BSD-3-Clause |
| **Flame** | 2D-pelimoottori ja animaatiot | MIT |
| **Flutter Riverpod** | Reaktiivinen tilanhallinta | MIT |
| **Equations** | Matemaattiset ratkaisijat | MIT |
| **Flutter SVG** | Vektorigrafiikan renderöinti | MIT |
| **Freezed** | Immuuttomat datamallit | MIT |
| **Intl** | Kansainvälistyminen ja lokalisointi | BSD-3-Clause |
| **Shared Preferences** | Paikallinen asetusten tallennus | BSD-3-Clause |
| **JSON Annotation** | JSON-serialisointi | BSD-3-Clause |


