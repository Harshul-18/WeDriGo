// The people the app knows besides the user of this phone.
//
// There is no user database yet: these are made-up demo people, built into
// the app. A technician picks their site manager from [demoManagers]; a
// manager assigns jobs to [demoTechnicians]. A real version would load both
// from the server.

/// One person: a site manager or a technician.
class Person {
  final String name;
  final String phone;

  /// The manager's site (an id from sites.csv). Empty for technicians.
  final String siteId;

  const Person(this.name, this.phone, {this.siteId = ''});
}

/// Site managers a technician can choose during setup. Made up.
const List<Person> demoManagers = [
  Person('Anna Becker', '+49 151 0000 0101', siteId: 'suderdeich'),
  Person('Jonas Weber', '+49 151 0000 0102', siteId: 'schonwohld'),
  Person('Lea Hoffmann', '+49 151 0000 0103', siteId: 'natenstedt'),
  Person('Paul Wagner', '+49 151 0000 0104', siteId: 'leiferde'),
];

/// Technicians a site manager can assign work to. Made up.
const List<Person> demoTechnicians = [
  Person('Max Schulz', '+49 151 0000 0201'),
  Person('Sara Klein', '+49 151 0000 0202'),
  Person('Tom Richter', '+49 151 0000 0203'),
];

/// The phone number of [name], when it is a demo person.
String? demoPhoneOf(String name) {
  for (final p in [...demoManagers, ...demoTechnicians]) {
    if (p.name == name) return p.phone;
  }
  return null;
}

/// The site manager of [me] (a technician), or the first demo manager.
Person siteManagerOf(dynamic me) {
  final String name = me?.managerName ?? '';
  for (final m in demoManagers) {
    if (m.name == name) return m;
  }
  return name.isEmpty ? demoManagers.first : Person(name, me?.managerPhone ?? '');
}
