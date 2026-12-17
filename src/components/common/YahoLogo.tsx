import React from 'react';

interface YahoLogoProps {
  className?: string;
  variant?: 'default' | 'inverted';
}

/**
 * 야호트래블(YAHO TRAVEL) 공식 심볼 — 화지 인장 후지 (Washi Seal Fuji)
 * - default: 연살구 한지(#F8ECE0) 바탕 위 쪽빛 남색(#183454) + 살구 테라코타(#C4714A)
 * - inverted: 다크 네이비 배경용 화지(#F8ECE0) + 라이트 살구(#E4A17E)
 */
export const YahoLogo: React.FC<YahoLogoProps> = ({
  className = 'w-8 h-8',
  variant = 'default',
}) => {
  const primary = variant === 'inverted' ? '#F8ECE0' : '#183454';
  const accent = variant === 'inverted' ? '#E4A17E' : '#C4714A';

  return (
    <svg
      xmlns="http://www.w3.org/2000/svg"
      viewBox="0 0 64 64"
      className={className}
      role="img"
      aria-label="야호트래블 로고"
    >
      <circle cx="32" cy="32" r="25" fill="none" stroke={primary} strokeWidth="2.1" />
      <path
        d="M 10.2 44 Q 22 38.5 28 23 L 36 23 Q 42 38.5 53.8 44"
        fill="none"
        stroke={primary}
        strokeWidth="2.3"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
      <path
        d="M 23.7 31.9 Q 27 34.4 29.4 31.8 Q 32 29.5 34.6 31.8 Q 37 34.4 40.3 31.9"
        fill="none"
        stroke={primary}
        strokeWidth="1.9"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
      <circle cx="43.5" cy="19.5" r="3.5" fill="none" stroke={accent} strokeWidth="2.1" />
      <path
        d="M 21 49.2 Q 32 47.4 43 49.2"
        fill="none"
        stroke={accent}
        strokeWidth="2.1"
        strokeLinecap="round"
      />
    </svg>
  );
};
