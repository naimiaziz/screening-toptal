// Angular 21 apps are zoneless by default, but the TestBed helpers used by these specs
// (fakeAsync/tick, waitForAsync) still need zone.js - hence the devDependency.
// Each spec file calls getTestBed().initTestEnvironment(...) itself, so it must NOT be
// initialised here as well ("Cannot set base providers because it has already been called").
import 'zone.js';
import 'zone.js/testing';
