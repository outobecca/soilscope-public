# Avoin kehitys ja ilmaisten tekoälytyökalujen hyödyntäminen

SoilScope on avoimen lähdekoodin tieteellinen simulaattori, jota tutkijat, opiskelijat ja kehittäjät voivat edistää myös **maksuttomilla tekoälyavusteisilla kehitystyökaluilla** (kuten Freebuff) ilman kuukausimaksuja tai omia maksullisia rajapinta-avaimia — kunhan tieteellisen ohjelmistokehityksen toistettavuus- ja laatuvaatimuksista pidetään kiinni.

Tämä sivu tiivistää käytännön työnkulun tutkimusdokumentista:
- [Tutkimusdokumentti: Freebuff-kehitysympäristö ja SoilScope-jatkokehitys (PDF)](../docs/Tutkimusdokumentti_%20Freebuff-kehitysymp%C3%A4rist%C3%B6%20ja%20SoilScope-jatkokehitys.pdf)

---

## 1. Milloin ilmaiset tekoälytyökalut sopivat SoilScopen kehitykseen?

| Osa-alue | Soveltuvuus | Reunaehto |
| :--- | :--- | :--- |
| **Koodikanta-auditointi ja arkkitehtuurikartoitus** | Erinomainen | Raportoidut löydökset verifioidaan aina oikeasta lähdekoodista ja testeistä. |
| **Käyttöliittymä-, visualisointi- ja animaatioiterointi** | Erinomainen | Suorituskykyväitteet todennetaan profiiliajoilla (`PERFORMANCE.md`), ei silmämääräisesti. |
| **Testien ja dokumentaation laajentaminen** | Erinomainen | Kaikki muutokset läpäisevät `tool/release_check.sh`- ja PR-laatuportit. |
| **Tieteellinen ydinlogiikka ja validointidata** | Varauksin / tarkistettuna | Pilvimallit eivät saa koskaan keksiä mitattua kenttädataa; fysiikkapäivitykset vaativat tutkijan tarkistuksen, säilyvyystestit ja mallin sormenjäljen (`ModelParameterSet`) hallitun päivityksen. |

---

## 2. Viisi periaatetta kontribuutioille

1. **Erillinen kehityshaara ja pienet kommitit:** Tee kaikki kokeilut omassa haarassa `master`-haaran vakauden turvaamiseksi ja jaa muutokset selkeisiin, arvioitaviin kommitteihin.
2. **Julkinen ja ei-sensitiivinen aineisto:** Älä koskaan vie pilvipohjaisiin ilmaistyökaluihin salaisuuksia, rajapinta-avaimia, henkilötietoja tai julkaisematonta luottamuksellista tutkimusdataa.
3. **Erota havainnollistava kuvio mitatusta datasta:** Kuten [docs/validation/README.md](../docs/validation/README.md) määrittelee, synteettistä mallidataa ei saa esittää kenttävalidointina.
4. **Konfiguraatio piilotettujen vakioiden sijaan:** Kaikki mallin tuloksiin vaikuttavat parametrit kuuluvat `ModelConfig`-karttaan ja `ModelParameterSet`-sormenjälkeen (`dart run tool/model_version.dart`).
5. **Deterministinen varmennus ennen yhdistämistä:** Aja aina täysi julkaisuportti ennen Pull Requestia:
   ```bash
   tool/release_check.sh
   ```
   Portti tarkistaa mallin sormenjäljen, uusien Dart-tiedostojen muotoilun, staattisen analyysin (`--fatal-infos`), kaksikielisyyden (`check_l10n.py`, `check_hardcoded_finnish.py`), koko testisarjan, `domain/`- ja `services/`-kattavuusrajat, validointiportit sekä tuotanto-web-käännöksen.

---

## 3. Esimerkkityönkulku (Freebuff / vastaava ilmainen agenttityökalu)

1. **Vaihe 1 — Auditointi:** Aja laaja kontekstianalyysi kehityshaarassa ja kirjaa löydökset priorisoiduksi listaksi (esim. `AUDIT.md` / `EFFICIENCY_REVIEW.md`).
2. **Vaihe 2 — Testivetoinen korjaus:** Lisää ensin toistava yksikkö- tai widget-testi jokaiselle korjattavalle puutteelle, toteuta korjaus ja varmista ettei mallin sormenjälki tai referenssitulos muutu vahingossa.
3. **Vaihe 3 — Laatuportti ja arviointi:** Aja `tool/release_check.sh`, tarkista `git diff` ihmissilmin ja avaa Pull Request `master`-haaraan.
