// Typed components with friendly names over the maemo-react elements.
import type { ReactNode } from 'react';
import type { MaemoIntrinsicElements, WidgetTarget } from '@maemo-react/types';

type El<K extends keyof MaemoIntrinsicElements> = MaemoIntrinsicElements[K];

export type WindowProps = El<'hildon-window'>;

/** A top-level window: a HildonWindow on the tablet. It takes one child. */
export function Window(props: WindowProps) {
  return <hildon-window {...props} />;
}

export type BoxProps = Omit<El<'gtk-vbox'>, 'children'> & {
  /** Put the children in a column. Default: a row. */
  vertical?: boolean;
  children?: ReactNode;
};

/** A row or a column of children. */
export function Box({ vertical = false, ...rest }: BoxProps) {
  return vertical ? <gtk-vbox {...rest} /> : <gtk-hbox {...rest} />;
}

export type LabelProps = El<'gtk-label'>;

/** Text. The children must be text. */
export function Label(props: LabelProps) {
  return <gtk-label {...props} />;
}

export type ButtonProps = Omit<El<'gtk-button'>, 'onClicked'> & {
  onClick?: () => void;
};

/** A push button. The children are its label. */
export function Button({ onClick, ...rest }: ButtonProps) {
  return <gtk-button {...rest} onClicked={onClick ? () => onClick() : undefined} />;
}

export type EntryProps = Omit<El<'gtk-entry'>, 'text' | 'onChanged'> & {
  /** The text. Give it to make a controlled entry. */
  value?: string;
  /** Called with the new text after each change. */
  onChangeText?: (text: string) => void;
};

/** A one-line text field. */
export function Entry({ value, onChangeText, ...rest }: EntryProps) {
  return (
    <gtk-entry
      {...rest}
      text={value}
      onChanged={onChangeText ? (target: WidgetTarget) => onChangeText(String(target.get('text') ?? '')) : undefined}
    />
  );
}

export type ScrolledWindowProps = El<'gtk-scrolled-window'>;

/** Scroll bars around one child. */
export function ScrolledWindow(props: ScrolledWindowProps) {
  return <gtk-scrolled-window {...props} />;
}
