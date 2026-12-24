export const BOARD_WIDTH = 1600;
export const BOARD_HEIGHT = 1000;
export const MAX_POINTS = 2000;
export const MAX_TEXT = 500;

export type Point = [number, number];
export type ShapeType = 'line' | 'arrow' | 'rect';
export type ShapeData = { x1: number; y1: number; x2: number; y2: number };

type ElementBase = {
	id: string;
	color: string;
	size: number;
	/** Set by the server, never sent by the client. */
	user_id?: string;
};

export type PenElement = ElementBase & { type: 'pen'; data: { points: Point[] } };
export type ShapeElement = ElementBase & { type: ShapeType; data: ShapeData };
export type TextElement = ElementBase & {
	type: 'text';
	data: { x: number; y: number; text: string };
};

export type BoardElement = PenElement | ShapeElement | TextElement;
export type Tool = BoardElement['type'] | 'select' | 'eraser';
