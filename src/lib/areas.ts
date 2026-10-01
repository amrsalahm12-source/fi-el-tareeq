/** Alexandria districts (west → east) for the student "about you" survey and the team filters. */
export const ALEX_AREAS: { ar: string; en: string }[] = [
  { ar: 'برج العرب', en: 'Borg El Arab' }, { ar: 'العامرية', en: 'Amreya' }, { ar: 'الهانوفيل', en: 'Hanoville' },
  { ar: 'البيطاش', en: 'Bitash' }, { ar: 'العجمي', en: 'Agami' }, { ar: 'الدخيلة', en: 'Dekheila' },
  { ar: 'المكس', en: 'Max' }, { ar: 'الورديان', en: 'Wardian' }, { ar: 'القباري', en: 'Qabbari' },
  { ar: 'كرموز', en: 'Karmouz' }, { ar: 'مينا البصل', en: 'Mina El Basal' }, { ar: 'الجمرك', en: 'Gomrok' },
  { ar: 'بحري / الأنفوشي', en: 'Bahary / Anfoushi' }, { ar: 'المنشية', en: 'Mansheya' }, { ar: 'محطة الرمل', en: 'Raml Station' },
  { ar: 'العطارين', en: 'Attarin' }, { ar: 'الشاطبي', en: 'Shatby' }, { ar: 'الأزاريطة', en: 'Azarita' },
  { ar: 'محرم بك', en: 'Moharam Bek' }, { ar: 'غربال', en: 'Ghorbal' }, { ar: 'الإبراهيمية', en: 'Ibrahimeya' },
  { ar: 'كامب شيزار', en: 'Camp Caesar' }, { ar: 'سبورتنج', en: 'Sporting' }, { ar: 'كليوباترا', en: 'Cleopatra' },
  { ar: 'سيدي جابر', en: 'Sidi Gaber' }, { ar: 'سموحة', en: 'Smouha' }, { ar: 'رشدي', en: 'Roushdy' },
  { ar: 'مصطفى كامل', en: 'Mostafa Kamel' }, { ar: 'بولكلي', en: 'Bolkly' }, { ar: 'فلمنج', en: 'Fleming' },
  { ar: 'جليم', en: 'Glim' }, { ar: 'سان استيفانو', en: 'San Stefano' }, { ar: 'زيزينيا', en: 'Zizinia' },
  { ar: 'لوران', en: 'Laurent' }, { ar: 'ثروت', en: 'Tharwat' }, { ar: 'سيدي بشر', en: 'Sidi Bishr' },
  { ar: 'فيكتوريا', en: 'Victoria' }, { ar: 'العصافرة', en: 'Asafra' }, { ar: 'الحضرة', en: 'Hadara' },
  { ar: 'باكوس', en: 'Bakos' }, { ar: 'الظاهرية', en: 'Zahreya' }, { ar: 'السيوف', en: 'Siouf' },
  { ar: 'الرأس السوداء', en: 'Ras El Soda' }, { ar: 'المندرة', en: 'Mandara' }, { ar: 'الملاحة', en: 'Mallaha' },
  { ar: 'المعمورة', en: 'Maamoura' }, { ar: 'المنتزه', en: 'Montaza' }, { ar: 'أبو قير', en: 'Abu Qir' },
  { ar: 'طوسون', en: 'Toson' }, { ar: 'أبيس', en: 'Abis' }, { ar: 'كفر عبده', en: 'Kafr Abdo' },
];
/** Stored in the database in Arabic; shown in the reader's language. */
export const areaLabel = (ar: string | null | undefined, lang: 'ar' | 'en') =>
  !ar ? '' : lang === 'ar' ? ar : ALEX_AREAS.find((a) => a.ar === ar)?.en ?? ar;

/** Free-time slots offered in the survey (keys are stored; labels come from i18n "sv.t.*"). */
export const FREE_TIMES = ['early', 'morning', 'noon', 'afternoon', 'evening', 'night', 'weekend'] as const;
