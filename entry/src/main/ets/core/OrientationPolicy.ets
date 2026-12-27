export enum VideoShape {
  Landscape = 'landscape',
  Portrait = 'portrait',
  Square = 'square'
}

export enum PlayOrientation {
  Landscape = 'landscape',
  Portrait = 'portrait'
}

export class OrientationDecision {
  landscapeMode: boolean;
  reasonText: string;

  constructor(landscapeMode: boolean, reasonText: string) {
    this.landscapeMode = landscapeMode;
    this.reasonText = reasonText;
  }
}

export class PlayerOrientationPolicy {
  static shape(w: number, h: number): VideoShape {
    if (w <= 0 || h <= 0) return VideoShape.Square; // Unknown -> default portrait
    if (w > h) return VideoShape.Landscape;
    if (h > w) return VideoShape.Portrait;
    return VideoShape.Square;
  }

  static decide(manual: PlayOrientation | undefined, width: number, height: number): OrientationDecision {
    if (manual !== undefined) {
      return new OrientationDecision(manual === PlayOrientation.Landscape, '已手动切换方向');
    }
    const s = PlayerOrientationPolicy.shape(width, height);
    if (s === VideoShape.Landscape) return new OrientationDecision(true, '宽>高 自动横屏');
    if (s === VideoShape.Portrait) return new OrientationDecision(false, '高>宽 自动竖屏');
    return new OrientationDecision(false, '宽=高 方形默认竖屏');
  }

  static shouldCorrectOnFirstFrame(firstFrameCorrected: boolean, oldW: number, oldH: number, newW: number, newH: number): boolean {
    if (newW <= 0 || newH <= 0) return false;
    if (firstFrameCorrected) return false;
    return PlayerOrientationPolicy.shape(oldW, oldH) !== PlayerOrientationPolicy.shape(newW, newH);
  }
}
