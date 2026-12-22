import assert from 'node:assert/strict';
import { softwareKeyboardOpen } from './mobileKeyboard.ts';

assert.equal(softwareKeyboardOpen({
  innerHeight: 844, viewportHeight: 844, viewportScale: 1, editableFocused: true,
}), false);
assert.equal(softwareKeyboardOpen({
  innerHeight: 844, viewportHeight: 500, viewportScale: 1, editableFocused: true,
}), true);
assert.equal(softwareKeyboardOpen({
  innerHeight: 844, viewportHeight: 422, viewportScale: 2, editableFocused: false,
}), false);
assert.equal(softwareKeyboardOpen({
  innerHeight: 844, viewportHeight: 422, viewportScale: 2, editableFocused: true,
}), false);
assert.equal(softwareKeyboardOpen({
  innerHeight: 844, viewportHeight: 500, viewportScale: 1, editableFocused: false,
}), false);
assert.equal(softwareKeyboardOpen({
  innerHeight: 390, viewportHeight: 390, viewportScale: 1, editableFocused: true,
}), false);
assert.equal(softwareKeyboardOpen({
  innerHeight: 844, viewportHeight: 730, viewportScale: 1, editableFocused: true,
}), false);

console.log('mobileKeyboard.test.ts PASS');
