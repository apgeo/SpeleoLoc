# Căutare

[← Înapoi la cuprins](../README.md)

O singură casetă de căutare pentru tot ce este stocat pe telefon: locuri,
peșteri, zone de peșteră, ture și documente, inclusiv **textul din
interiorul** documentelor PDF și text. Funcționează fără conexiune, iar
nimic din ce scrieți sau păstrați nu pleacă de pe telefon.

## Cum o deschideți

- Pe [pagina principală](home-screen.md), apăsați **Caută** (lupa) în
  bara de acțiuni sau în bara de sus, când bara de acțiuni este ascunsă.
- Pe majoritatea celorlalte ecrane, deschideți meniul **⋮** și apăsați
  **Caută**.

## Unde se caută

| Fel | Ce se ia în seamă |
| --- | --- |
| **Locuri** | Titlul, descrierea și identificatorii codului de loc și ai codului QR |
| **Peșteri** | Titlul, descrierea, indexul peșterii și numele ariei de suprafață |
| **Zone de peșteră** | Titlul și descrierea |
| **Ture** | Titlul, descrierea, jurnalul și notele punctelor turei |
| **Documente** | Titlul, descrierea și textul din fișier |

Textul se citește din fișierele **PDF**, din **documentele cu text
formatat** ale aplicației și din fișierele text simplu, Markdown și CSV.
Fișierele Word, OpenDocument și RTF se găsesc numai după titlu și
descriere.

## Cum scrieți o căutare

- Majusculele și diacriticele nu contează: `pestera` găsește *Peștera*.
- Începutul cuvântului este de ajuns: `sif` găsește *sifon*. Mijlocul unui
  cuvânt nu este.
- La cuvintele de cel puțin cinci litere ultima vocală nu se ia în seamă,
  așa că `galerie` găsește și *galeria*, și *galerii*.
- Când scrieți mai multe cuvinte, trebuie găsite toate, în orice ordine.
  Puteți adăuga numele unei peșteri ca să rămână numai ce ține de ea:
  `sifon` și apoi numele peșterii.

## Cum citiți rezultatele

Rezultatele sunt grupate pe feluri, cu un rând de butoane deasupra prin
care păstrați un singur fel. Fiecare rezultat arată numele, peștera sau
locul de care ține și fragmentul de text potrivit, cu cuvintele găsite
îngroșate. Când un titlu de grup are **+** după număr, există mai multe
rezultate decât cele afișate; adăugați un cuvânt ca să le restrângeți.

La un PDF, rezultatul spune și pagina cu potrivirea cea mai bună și câte
alte pagini se potrivesc.

Apăsarea pe un rezultat îl deschide: un loc, o peșteră sau o tură își
deschide pagina, o zonă de peșteră deschide peștera ei, iar un document se
deschide în vizualizator. Un PDF se deschide **la pagina găsită**.

## Prima citire a documentelor

Textul unui document trebuie citit o dată înainte de a putea fi căutat.
Aplicația face asta cât timp pagina de căutare este deschisă, iar un rând
sub caseta de căutare arată cât a citit: „Se citesc documentele: 12 din
80”. Puteți căuta între timp; rezultatele se completează pe măsură ce
documentele sunt citite. Dacă părăsiți pagina, citirea se oprește și
continuă când o deschideți din nou. Un document este recitit numai când i
se schimbă fișierul.

La sfârșit, pagina spune câte documente nu au text care poate fi căutat.
Acestea sunt:

- **scanările** — pagini care sunt imagini ale unui text. Aplicația nu
  recunoaște literele din imagini;
- fișierele deteriorate sau protejate cu parolă.

Ele se găsesc în continuare după titlu și descriere.

Ce s-a citit se păstrează în memoria cache a aplicației, pe telefon. Nu
face parte din niciun export și din nicio sincronizare. Dacă sistemul sau
dumneavoastră goliți memoria cache, aplicația citește documentele din nou
la următoarea căutare.

## Vezi și

- [Documente](documents.md)
- [Locuri din peșteră](cave-places.md)
- [Ture](trips.md)
- [Coduri de loc și identificatori QR](place-code-identifiers.md)
- [Filtrare, sortare și selecție în liste](lists-filter-sort-select.md)
