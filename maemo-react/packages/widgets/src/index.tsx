// Typed components with friendly names over the maemo-react elements.
import type { ReactNode } from 'react';
import type { CommonProps, ListColumn, ListRow, MaemoIntrinsicElements, WidgetTarget } from '@maemo-react/types';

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

export type { ListColumn, ListRow } from '@maemo-react/types';

export type ListProps<Row extends ListRow> = Pick<CommonProps, 'key' | 'ref' | 'expand' | 'fill' | 'padding' | 'packType'> & {
  data: readonly Row[];
  /** Read when the list mounts. To change the fields or kinds, give the List a new key. */
  columns: readonly ListColumn[];
  /** The key of the selected row, or null. Give it to control the selection. */
  selected?: string | null;
  onSelect?: (key: string | null, row: Row | null) => void;
  /** The user tapped a toggle. The row keeps its old value until data changes. */
  onToggle?: (key: string, field: string, value: boolean, row: Row) => void;
  /** Default: true when a column has a title. */
  headersVisible?: boolean;
  widthRequest?: number;
  heightRequest?: number;
};

/**
 * A list of rows in a GtkTreeView, inside a ScrolledWindow. It takes no
 * children: the rows come from data, and only the changed rows go to GTK.
 */
export function List<Row extends ListRow>({ data, columns, onSelect, onToggle, headersVisible, expand, fill, padding, packType, ...rest }: ListProps<Row>) {
  const rowOf = (key: string | null) => (key === null ? null : (data.find((r) => r.key === key) ?? null));
  return (
    <ScrolledWindow expand={expand} fill={fill} padding={padding} packType={packType}>
      <gtk-tree-view
        {...rest}
        data={data}
        columns={columns}
        headersVisible={headersVisible ?? columns.some((c) => c.title !== undefined)}
        onSelect={onSelect ? (key) => onSelect(key, rowOf(key)) : undefined}
        onToggle={onToggle ? (key, field, value) => onToggle(key, field, value, rowOf(key)!) : undefined}
      />
    </ScrolledWindow>
  );
}
