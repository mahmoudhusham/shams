import 'package:shams_engine/shams_engine.dart';

/// Worked example from the spec (Omdurman, inverter idle 35 W).
const fridge = Device(
    id: 'fridge', kind: 'fridge', watts: 150, qty: 1, block: TimeBlock.allDay,
    hours: 24, duty: 0.4, isFridge: true, isMotor: true);
const fans = Device(
    id: 'fans', kind: 'fan', watts: 75, qty: 2, block: TimeBlock.night, hours: 10);
const leds = Device(
    id: 'leds', kind: 'led', watts: 9, qty: 5, block: TimeBlock.evening, hours: 6);
const tv = Device(
    id: 'tv', kind: 'tv', watts: 80, qty: 1, block: TimeBlock.evening, hours: 4);
const chargers = Device(
    id: 'chargers', kind: 'charger', watts: 10, qty: 4, block: TimeBlock.afternoon, hours: 2);
const pump = Device(
    id: 'pump', kind: 'pump', watts: 750, qty: 1, block: TimeBlock.morning,
    hours: 0.5, isMotor: true);

const workedDevices = [fridge, fans, leds, tv, chargers, pump];

SystemProfile workedProfile({Inverter? inverter}) => SystemProfile(
      id: 'home',
      name: 'Home',
      areaId: 'omdurman',
      panels: const [
        PanelGroup(count: 4, pmaxW: 550, facing: Facing.south, shade: Shade.none,
            ageYears: 0, vocV: 49.5, panelsInSeries: 4)
      ],
      battery: const BatteryBank(
          chemistry: Chemistry.gel, unitV: 12, unitAh: 200, unitCount: 2,
          connection: BatteryConnection.series, weightKgPerUnit: 41),
      inverter: inverter ??
          const Inverter(ratedW: 3000, surgeW: 6000, batteryV: 24, idleW: 35, maxPvV: 145),
      devices: workedDevices,
      grid: const GridSupply(availability: GridAvailability.never),
    );
