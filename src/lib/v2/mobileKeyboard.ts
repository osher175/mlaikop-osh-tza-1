const NON_EDITABLE_INPUT_TYPES = new Set([
  'button', 'checkbox', 'radio', 'file', 'hidden', 'image', 'reset', 'submit', 'range',
]);

export const KEYBOARD_HEIGHT_DROP_PX = 120;
export const PINCH_ZOOM_SCALE = 1.01;

export const isEditableElement = (element: Element | null): boolean => {
  if (!element || !(element instanceof HTMLElement)) return false;
  if (element.isContentEditable) return true;
  if (element.tagName === 'TEXTAREA' || element.tagName === 'SELECT') return true;
  if (element.tagName !== 'INPUT') return false;
  return !NON_EDITABLE_INPUT_TYPES.has((element as HTMLInputElement).type);
};

export const softwareKeyboardOpen = (input: {
  innerHeight: number;
  viewportHeight: number;
  viewportScale: number;
  editableFocused: boolean;
}): boolean => {
  if (!input.editableFocused) return false;
  if (input.viewportScale > PINCH_ZOOM_SCALE) return false;
  return input.innerHeight - input.viewportHeight > KEYBOARD_HEIGHT_DROP_PX;
};
