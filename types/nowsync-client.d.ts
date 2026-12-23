// Client-side ServiceNow globals for completion. Written for nowsync.nvim from the documented behaviour of
// the APIs; copied into the workspace by :NowSync types. Signatures are kept loose on purpose.

type NowSyncValue = string | number | boolean;

interface NowSyncOption { id: string; value: string; textContent: string }

/** The form in classic UI, workspaces, Service Portal and catalog items. Not every method exists everywhere. */
interface NowSyncForm {
  getValue(field: string): string;
  setValue(field: string, value: NowSyncValue, displayValue?: string | string[]): void;
  clearValue(field: string): void;
  getDisplayValue(): string;
  getIntValue(field: string): number;
  getDecimalValue(field: string): number;
  getBooleanValue(field: string): boolean;
  /** Pass a callback: without one the call blocks the browser and fails in portals and workspaces. */
  getReference(field: string, callback?: (record: any) => void): any;
  getTableName(): string;
  getUniqueValue(): string;
  getSysId(): string;
  isNewRecord(): boolean;
  isMandatory(field: string): boolean;
  setMandatory(field: string, mandatory: boolean): void;
  setReadOnly(field: string, readOnly: boolean): void;
  setDisabled(field: string, disabled: boolean): void;
  /** Hides the field and keeps its space. */
  setVisible(field: string, visible: boolean): void;
  /** Hides the field and closes the gap. */
  setDisplay(field: string, display: boolean): void;
  setLabelOf(field: string, label: string): void;
  getLabelOf(field: string): string;
  addOption(field: string, value: string, label: string, index?: number): void;
  removeOption(field: string, value: string): void;
  clearOptions(field: string): void;
  getOption(field: string, value: string): NowSyncOption | null;
  addInfoMessage(message: string): void;
  addErrorMessage(message: string): void;
  clearMessages(): void;
  showFieldMsg(field: string, message: string, type?: "info" | "error" | "warning", scrollForm?: boolean): void;
  hideFieldMsg(field: string, clearAll?: boolean): void;
  addDecoration(field: string, icon: string, title: string, color?: string): void;
  removeDecoration(field: string, icon: string, title: string, color?: string): void;
  flash(field: string, color: string, count: number): void;
  getControl(field: string): any;
  getElement(field: string): any;
  getSection?(name: string): any;
  getSectionNames(): string[];
  setSectionDisplay(section: string, display: boolean): boolean;
  isSectionVisible(section: string): boolean;
  activateTab(index: number): void;
  hideRelatedList(list: string): void;
  showRelatedList(list: string): void;
  hideRelatedLists(): void;
  showRelatedLists(): void;
  getActionName(): string;
  getParameter(name: string): string;
  hasField(field: string): boolean;
  isLiveUpdating(): boolean;
  refreshSlushbucket(field: string): void;
  save(): void;
  submit(action?: string): void;
  disableAttachments(): void;
  enableAttachments(): void;
}

interface NowSyncUser {
  firstName: string;
  lastName: string;
  userName: string;
  userID: string;
  getFullName(): string;
  getClientData(key: string): string;
  /** True for admins as well; use hasRoleExactly to test for the role itself. */
  hasRole(role: string): boolean;
  hasRoleExactly(role: string): boolean;
  hasRoleFromList(roles: string): boolean;
  hasRoles(): boolean;
}

interface NowSyncList {
  getChecked(): string;
  getQuery(options?: { orderby?: boolean; groupby?: boolean; fixed?: boolean; all?: boolean }): string;
  getFixedQuery(): string;
  getListName(): string;
  getTableName(): string;
  getTitle(): string;
  getView(): string;
  getRowCount(): number;
  getTotalRows(): number;
  getRowsPerPage(): number;
  getOrderBy(): string;
  getGroupBy(): string;
  getParentTable(): string;
  getRelated(): string;
  setFilter(query: string): void;
  setFilterAndRefresh(query: string): void;
  setOrderBy(field: string): void;
  addFilter(query: string): void;
  refresh(firstRow?: number): void;
  refreshWithOrderBy(...fields: string[]): void;
}

/** Calls a client-callable script include. Name the method with addParam("sysparm_name", ...). */
declare class GlideAjax {
  constructor(scriptInclude: string, endpoint?: string);
  addParam(name: string, value: NowSyncValue): void;
  getParam(name: string): string;
  getParams(): Record<string, string>;
  /** The answer text of the call. */
  getXMLAnswer(callback: (answer: string) => void): void;
  getXML(callback: (response: any) => void): void;
  setScope(scope: string): void;
  setErrorCallback(callback: (response: any) => void): void;
}

declare class GlideModal {
  constructor(id: string, readOnly?: boolean, width?: number | string);
  setTitle(title: string): void;
  setPreference(name: string, value: any): void;
  getPreference(name: string): any;
  setWidth(width: number | string): void;
  setBody(html: any): void;
  render(): void;
  renderWithContent(html: any): void;
  switchView(view: string): void;
  destroy(): void;
}

declare class GlideDialogWindow {
  constructor(id: string, readOnly?: boolean, width?: number, height?: number);
  setTitle(title: string): void;
  setPreference(name: string, value: any): void;
  setSize(width: number, height: number): void;
  adjustBodySize(): void;
  render(): void;
  destroy(): void;
}

/** Service Portal helper, injected into widget client controllers. */
interface NowSyncPortalUtil {
  addInfoMessage(message: string): void;
  addErrorMessage(message: string): void;
  addTrivialMessage(message: string): void;
  clearMessages(): void;
  createUid(pattern: string): string;
  format(template: string, values: Record<string, any>): string;
  get(widgetId: string, data?: any): Promise<any>;
  get(scope: any, callback?: (response: any) => void): Promise<any>;
  parseAttributes(attributes: string): Record<string, string>;
  recordWatch(scope: any, table: string, filter: string, callback: (event: any, data: any) => void): void;
  refresh(scope: any): Promise<any>;
  scrollTo(selector: string, milliseconds?: number): void;
  setBreadCrumb(scope: any, items: { label: string; url?: string }[]): void;
  setSearchPage(page: string): void;
  update(scope: any): Promise<any>;
}

interface NowSyncPortalModal {
  open(options: Record<string, any>): Promise<any>;
  alert(message: string): Promise<any>;
  confirm(message: string): Promise<any>;
  prompt(message: string, defaultValue?: string): Promise<string>;
}

declare const g_form: NowSyncForm;
declare const g_user: NowSyncUser;
declare const g_list: NowSyncList;
/** Values a display business rule put on g_scratchpad. */
declare const g_scratchpad: Record<string, any>;
declare const spUtil: NowSyncPortalUtil;
declare const spModal: NowSyncPortalModal;
declare const NOW: Record<string, any>;
/** The controller of a Service Portal widget client script: api.controller = function() { ... } */
declare const api: { controller: any };
/** Translated text of a UI message. */
declare function getMessage(key: string, callback?: (message: string) => void): string;
/** The form's classic UI helper to submit through a UI action: gsftSubmit(null, g_form.getFormElement(), "name") */
declare function gsftSubmit(control: any, form?: any, action?: string): any;
declare function gel(id: string): any;
