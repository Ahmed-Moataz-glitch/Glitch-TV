/// Maps known XMLTV feed channel IDs (lowercased) to the app's canonical channel IDs.
class EpgChannelAliases {
  static const Map<String, String> feedChannelToAppChannel = {
    // open-epg saudiarabia1.xml.gz (Arabic schedules)
    'al arabiya hd.sa': 'Alarabiya.ae',
    'al resalah.sa': 'AlResalah.sa',
    'saudi quran.sa': 'AlQuranAlKareemTV.sa',
    'lbc.sa': 'LBC.sa',
    'mbc 3.sa': 'MBC3USA.us',
    'mbc drama hd.sa': 'MBCDrama.ae',
    'mbc masr.sa': 'MBCMasr.eg',
    'mbc masr 2.sa': 'MBCMasr2.eg',
    'oman tv.sa': 'OmanTV.om',
    'oman al thakafeyah.sa': 'OmanTVCultural.om',
    'rotana cinema masr.sa': 'RotanaCinemaEgypt.eg',
    'rotana cinema hd.sa': 'RotanaCinemaKSA.sa',
    'rotana classic hd.sa': 'RotanaClassic.sa',
    'rotana clip.sa': 'RotanaClip.sa',
    'rotana comedy.sa': 'RotanaComedy.sa',
    'rotana drama hd.sa': 'RotanaDrama.sa',
    'rotana khalijia hd.sa': 'RotanaKhalijia.sa',
    'rotana music hd.sa': 'RotanaMusic.sa',
    'space toon.sa': 'SpacetoonArabic.ae',

    // epgshare01 SA2 (Aflam)
    'en:.aflam.sa': 'Aflam.sa',

    // open-epg austria1.xml.gz (Red Bull TV)
    'red bull tv.at': 'RedBullTV.at',

    // epgshare01 RALLY_TV1 (Rally TV)
    'rally.tv.de': 'RallyTV.us',

    // epgshare01 PLEX1 (Monster Jam)
    'plex.tv.monster.jam.plex': 'MonsterJam.us',
  };
}
