import type { BoardElement } from './types';

const FONT_FAMILY = 'ui-sans-serif, system-ui, sans-serif';
const LINE_HEIGHT = 1.25;

export function fontSize(size: number): number {
	return 16 + size * 3;
}

export function drawElement(ctx: CanvasRenderingContext2D, el: BoardElement) {
	ctx.save();
	ctx.strokeStyle = el.color;
	ctx.fillStyle = el.color;
	ctx.lineWidth = el.size;
	ctx.lineCap = 'round';
	ctx.lineJoin = 'round';

	switch (el.type) {
		case 'pen': {
			const { points } = el.data;
			if (points.length === 0) break;
			ctx.beginPath();
			ctx.moveTo(points[0][0], points[0][1]);
			// Curve through midpoints so fast strokes don't look angular.
			for (let i = 1; i < points.length - 1; i++) {
				const [x, y] = points[i];
				const [nx, ny] = points[i + 1];
				ctx.quadraticCurveTo(x, y, (x + nx) / 2, (y + ny) / 2);
			}
			const last = points[points.length - 1];
			ctx.lineTo(last[0], last[1]);
			ctx.stroke();
			break;
		}
		case 'line':
		case 'arrow': {
			const { x1, y1, x2, y2 } = el.data;
			ctx.beginPath();
			ctx.moveTo(x1, y1);
			ctx.lineTo(x2, y2);
			if (el.type === 'arrow') {
				const angle = Math.atan2(y2 - y1, x2 - x1);
				const head = Math.min(12 + el.size * 3, Math.hypot(x2 - x1, y2 - y1));
				for (const side of [-1, 1]) {
					const a = angle + (side * Math.PI) / 7;
					ctx.moveTo(x2, y2);
					ctx.lineTo(x2 - head * Math.cos(a), y2 - head * Math.sin(a));
				}
			}
			ctx.stroke();
			break;
		}
		case 'rect': {
			const { x1, y1, x2, y2 } = el.data;
			ctx.strokeRect(Math.min(x1, x2), Math.min(y1, y2), Math.abs(x2 - x1), Math.abs(y2 - y1));
			break;
		}
		case 'text': {
			ctx.font = `${fontSize(el.size)}px ${FONT_FAMILY}`;
			ctx.textBaseline = 'middle';
			ctx.fillText(el.data.text, el.data.x, el.data.y);
			break;
		}
	}
	ctx.restore();
}

function distanceToSegment(
	x: number,
	y: number,
	x1: number,
	y1: number,
	x2: number,
	y2: number
): number {
	const dx = x2 - x1;
	const dy = y2 - y1;
	const lengthSq = dx * dx + dy * dy;
	const t =
		lengthSq === 0 ? 0 : Math.max(0, Math.min(1, ((x - x1) * dx + (y - y1) * dy) / lengthSq));
	return Math.hypot(x - (x1 + t * dx), y - (y1 + t * dy));
}

/** Whether board point (x, y) touches the element. `ctx` is only used to measure text. */
export function hitTest(
	ctx: CanvasRenderingContext2D,
	el: BoardElement,
	x: number,
	y: number
): boolean {
	const reach = el.size / 2 + 10;

	switch (el.type) {
		case 'pen': {
			const { points } = el.data;
			if (points.length === 1) return Math.hypot(x - points[0][0], y - points[0][1]) <= reach;
			for (let i = 1; i < points.length; i++) {
				const [x1, y1] = points[i - 1];
				const [x2, y2] = points[i];
				if (distanceToSegment(x, y, x1, y1, x2, y2) <= reach) return true;
			}
			return false;
		}
		case 'line':
		case 'arrow': {
			const { x1, y1, x2, y2 } = el.data;
			return distanceToSegment(x, y, x1, y1, x2, y2) <= reach;
		}
		case 'rect': {
			const { x1, y1, x2, y2 } = el.data;
			return (
				distanceToSegment(x, y, x1, y1, x2, y1) <= reach ||
				distanceToSegment(x, y, x2, y1, x2, y2) <= reach ||
				distanceToSegment(x, y, x2, y2, x1, y2) <= reach ||
				distanceToSegment(x, y, x1, y2, x1, y1) <= reach
			);
		}
		case 'text': {
			ctx.save();
			ctx.font = `${fontSize(el.size)}px ${FONT_FAMILY}`;
			const width = ctx.measureText(el.data.text).width;
			ctx.restore();
			const half = (fontSize(el.size) * LINE_HEIGHT) / 2;
			return x >= el.data.x && x <= el.data.x + width && Math.abs(y - el.data.y) <= half;
		}
	}
}
