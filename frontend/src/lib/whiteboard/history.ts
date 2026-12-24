import type { BoardElement } from './types';

export type Change =
	| { kind: 'add'; el: BoardElement }
	| { kind: 'delete'; el: BoardElement }
	| { kind: 'move'; before: BoardElement; after: BoardElement };

/** Changes that are undone and redone together, such as one eraser drag. */
export type Step = Change[];

export function invert(step: Step): Step {
	return step.toReversed().map((change): Change => {
		switch (change.kind) {
			case 'add':
				return { kind: 'delete', el: change.el };
			case 'delete':
				return { kind: 'add', el: change.el };
			case 'move':
				return { kind: 'move', before: change.after, after: change.before };
		}
	});
}
