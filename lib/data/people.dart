import 'repositories.dart';

/// A person the app can show and call. Names come from the user's profile
/// (Settings); the demo values are only defaults.
class Person {
  final String name;
  final String phone;

  const Person(this.name, this.phone);
}

/// The user's site manager.
Person siteManagerOf(Profile? me) {
  final p = me ?? Profile.demo;
  return Person(p.managerName, p.supervisorPhone);
}

/// Who leads [crew]: the user for their own crew, otherwise the name the
/// user entered. Other leads get demo phone numbers.
Person crewLead(String crew, Profile? me) {
  final p = me ?? Profile.demo;
  if (p.crew == crew) return Person(p.name, p.phone);
  final name = p.crewLeads[crew] ?? Profile.demo.crewLeads[crew] ?? crew;
  return Person(name, '+49 151 0000 000${crew.split(' ').last}');
}

/// "Crew 1 · Jonas Weber".
String crewWithLead(String crew, Profile? me) => '$crew · ${crewLead(crew, me).name}';
