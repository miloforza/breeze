// Queue IDs identify occurrences, including two copies of the same recording.
export function queueEdit(before = [], after = []) {
  const same = (left, right) => JSON.stringify(left) === JSON.stringify(right);
  let start = 0, end = 0;
  while (start < before.length && start < after.length && same(before[start], after[start])) start++;
  while (end < before.length - start && end < after.length - start &&
         same(before[before.length - 1 - end], after[after.length - 1 - end])) end++;
  if (start === before.length && start === after.length) return null;
  return {
    at: start, remove: before.slice(start, before.length - end).map(track => track.queueId),
    items: after.slice(start, after.length - end),
    beforeId: end ? before[before.length - end].queueId : null
  };
}

export function applyQueueEdit(queue, edit) {
  if (!edit || !Number.isInteger(edit.at) || edit.at < 0 || edit.at > queue.length ||
      !Array.isArray(edit.items) || !Array.isArray(edit.remove) ||
      edit.remove.some((id, i) => queue[edit.at + i]?.queueId !== id) ||
      (queue[edit.at + edit.remove.length]?.queueId ?? null) !== edit.beforeId) return null;
  const result = [...queue];
  result.splice(edit.at, edit.remove.length, ...edit.items);
  return result;
}

export function projectedPosition(pb, serverNow) {
  const elapsed = pb.playing && !pb.loading && pb.updatedAtServerMs
    ? Math.max(0, (serverNow - pb.updatedAtServerMs) / 1000) : 0;
  return Math.max(0, Number(pb.positionSec) || 0) + elapsed;
}
