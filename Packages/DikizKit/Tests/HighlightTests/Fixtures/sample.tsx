import React, { useState } from 'react';

type Props = { title: string; count?: number };

export const Card: React.FC<Props> = ({ title, count = 0 }) => {
  const [n, setN] = useState<number>(count);
  return (
    <section className="card" onClick={() => setN(n + 1)}>
      <h2>{title}</h2>
      <p>Clicked {n} times</p>
    </section>
  );
};
