import { describe, expect, it } from "vitest";
import { formatDistance } from "./distance";

describe("formatDistance", () => {
  it("shows whole metres under one kilometre", () => {
    expect(formatDistance(0)).toBe("0 m");
    expect(formatDistance(87.6)).toBe("88 m");
    expect(formatDistance(999)).toBe("999 m");
  });

  it("shows kilometres with a Vietnamese decimal comma from one kilometre", () => {
    expect(formatDistance(1000)).toBe("1 km");
    expect(formatDistance(2450)).toBe("2,5 km");
    expect(formatDistance(1_143_504)).toBe("1.143,5 km");
  });
});
